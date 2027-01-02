# frozen_string_literal: true

require_relative '../../../../skills/shaka/lib/shaka/post_implementation_report'
require 'digest'
require 'securerandom'
require_relative 'review_replay'
require_relative 'risk_replay_inputs'
require_relative 'risk_replay_state'

module Shaka
  module Evaluation
    # Reruns the checkpoint on historical heads to compare risk ratings, reusing the review replay's fixture,
    # isolation, budget and private records. Nothing reaches GitHub, so past labels and merge state stay unchanged.
    class RiskReplay < ReviewReplay
      CASES = File.expand_path('../../../risk-replay', __dir__)
      # The default risk bank for both commands.
      CASE_FILE = File.join(CASES, 'v1.jsonl')
      # The checkpoint names its reviewer as PROVIDER/FAMILY, as `post-implementation run` takes it, with --model.
      HOSTS = { 'anthropic/claude' => 'claude-code', 'openai/codex' => 'codex' }.freeze

      # The parser fills in this rating when a report omits one, so it marks a missing rating, not a judgment.
      def self.rated?(result)
        risk = result['risk']
        PostImplementationReport::RISK.include?(risk&.dig('rating')) && risk != PostImplementationReport::LEGACY_RISK
      end

      def initialize(options)
        super
        digest = options.fetch(:case_file) { Digest::SHA256.file(CASE_FILE).hexdigest }
        @comparison = { invocation: SecureRandom.uuid, reviewer: @reviewer, effort: options[:effort],
                        repeats: options.fetch(:repeat, 1), case_file: digest,
                        arms: options.slice(:baseline, :candidate) }
      end

      # Each arm reads the packet copy taken here, so an edit to a packet mid-run cannot reach one arm only;
      # the digests let the scorer refuse a packet that has changed since.
      def run(rows)
        same_policy!
        @comparison[:cases] = rows.map { |row| row.fetch('id') }
        @packets = rows.to_h { |row| [row.fetch('id'), File.binread(RiskReplayBank.path(row.fetch('packet')))] }
        @comparison[:packets] = @packets.transform_values { |bytes| Digest::SHA256.hexdigest(bytes) }
        with_helpers { run_batch(rows) { super } }
      end

      private

      def run_batch(rows)
        helper = @helpers.fetch(:baseline)
        RiskReplayBank.check_packets(helper, @packets)
        return yield if @options[:preview]

        @native_usage = NativeUsage.new(helper:, rate_root: @source, environment: RiskReplayInputs::RUBY)
        @comparison[:rate_card] = @native_usage.rate_card_hash
        @state = RiskReplayState.new(@directory)
        @state.synchronize(File::LOCK_EX) do
          @done, @routes = @state.start(@comparison, @options, rows)
          yield unless complete?
        end
      end

      def complete? = @done.size == @packets.size * 2 * @comparison.fetch(:repeats)

      def replay(row, arm) = (super unless @done&.include?([row.fetch('id'), arm.to_s, @repeat]))

      # Each arm's helper, chosen before any sign-in or spend and recorded with the rubric it holds. A rubric
      # comparison needs one private copy per arm. Model and settings comparisons share one copy.
      def with_helpers(&)
        revision = RiskReplayInputs.revision(@helper)
        Dir.mktmpdir('helpers-', @directory) { |directory| use(staged(directory, revision), revision, &) }
      end

      # The copies, provided the installation stayed at the recorded revision while it was copied. An update in
      # between would leave a record naming a helper other than the one that rated.
      def staged(directory, revision)
        helpers = RiskReplayInputs.stage(@helper, directory, @options[:candidate_rubric])
        return helpers if revision == RiskReplayInputs.revision(@helper)

        raise ArgumentError, 'The installed helper changed while the replay copied it; run the replay again'
      end

      def use(helpers, revision)
        @helpers = helpers
        @comparison[:tools] = RiskReplayInputs.tools(revision, @host, helpers, directory: @directory)
        yield
      end

      # Restoring a stale directory presents the same ID. The shared ledger refuses its second reservation.
      def reserve_call(row, arm) = @state.reserve(@budget, row.fetch('id'), arm.to_s, @repeat)

      def execute(row, arm, root, snapshot)
        raise IOError, 'Reviewer CLI version changed' if cli_changed?

        @launcher = @helpers.fetch(arm)
        @current_row = row
        # super returns usage after settlement, even for the call that exposed a different route.
        RiskReplayRecords.add_route(@routes ||= {}, @options.fetch(arm).fetch(:model), super)
      end

      def cli_changed? = RiskReplayInputs.version(reviewer_cli, @directory) != @comparison.dig(:tools, 'cli')
      def reviewer_cli = @codex_executable || RiskReplayInputs::CLIS.fetch(@host)

      def capture_environment(root, temporary) = super.merge(RiskReplayInputs::RUBY)

      # Checked before any sign-in or spend, and recorded, so the scorer applies the same policy the arms ran under.
      def same_policy!
        policies = @comparison.fetch(:arms).values.map { |arm| RiskReplayInputs.policy(@source, arm.fetch(:criteria)) }
        return @comparison[:policy] = policies.first if policies.uniq.one?

        raise ArgumentError,
              'The arms apply different risk areas or thresholds; keep them the same in both settings commits'
      end

      # A disabled checkpoint launches no reviewer, so it spent nothing; the replay still stops on its missing rating.
      def usage_for(result)
        return { 'cache_neutral_dollars' => 0, 'billed_dollars' => 0 } if result['status'] == 'opted_out'

        super
      end

      # Repeats measure whether one setting rates the same change the same way twice. Shifting the index
      # alternates which arm goes first on each repeat, as the reviewer replay alternates it by case.
      def replay_pair(row, index)
        index = @options[:positions].fetch(row.fetch('id')) if @options[:positions]
        @comparison.fetch(:repeats).times do |repeat|
          @repeat = repeat
          super(row, index + repeat)
        end
      end

      def completed?(result, row) = !result['cli_changed'] && super && self.class.rated?(result)

      def reviewer_values = {}

      def capture_record(*)
        record, status = super
        record['result']['cli_changed'] = true if cli_changed?
        success = status.success? && completed?(record.fetch('result'), @current_row)
        [record.merge('success' => !!success), status]
      end

      def write_record(id, bytes) = @state.write_record(id, bytes)

      def save_run(id, case_id, arm, record)
        @state.save(id, super(id, case_id, arm, record.merge('comparison' => @comparison, 'repeat' => @repeat)))
      end

      # The packet is reconstructed from the PR description, without later review results.
      def review_arguments(row, arm, root, snapshot)
        packet = File.join(File.dirname(root), 'checkpoint.packet.json')
        File.binwrite(packet, @packets.fetch(row.fetch('id')))
        chosen = @options.fetch(arm)
        arguments = ['post-implementation', 'run', '--root', root, '--base', row.fetch('base'),
                     '--head', row.fetch('head'), '--reviewer', @reviewer, '--ref', snapshot,
                     '--content-file', packet, '--timeout-seconds', '300',
                     '--model', chosen.fetch(:model)]
        arguments.push('--effort', @options.fetch(:effort)) if @options[:effort]
        arguments
      end
    end
  end
end
