# frozen_string_literal: true

require 'tmpdir'
require 'tempfile'
require_relative 'check'
require_relative 'reviewer_probe_selection'
require_relative '../reviewer_selection'
require_relative '../reviewer_settings'
require_relative '../local_review/cli'
require_relative '../opening_publication'
require_relative '../configuration/machine_reviewers'

module Shaka
  class Doctor
    # An explicit, potentially billable availability check using the reviewer's isolated adapter.
    class ReviewerProbe
      include Check

      PROMPT = 'Reply OK only. Do not use tools, read files, or perform a review.'
      GUIDANCE = 'Inspect local diagnostics. Keep configured model and effort; ask the user before changing them. ' \
                 'Timeouts and account model refusals do not establish a provider outage.'

      def self.run(root:, **)
        item = new(root:, path: ENV.fetch('PATH', ''), **).for_repository
        puts JSON.pretty_generate(item)
        item.fetch(:status) == 'healthy' ? 0 : 1
      end

      def initialize(root:, path:, timeout:, ref: nil, **selection)
        @root = OpeningCheckout.root(root) || File.realpath(root)
        @path = LocalReviewPathGuard.safe_path(path, candidate_root: @root, drop_candidate: true)
        @timeout = timeout
        @ref = ref
        @reviewers = selection[:reviewers]
        @startup = selection[:startup]
      end

      def for_repository
        raise Shaka::Error, '--ref must be a verified default-branch SHA' unless
          @ref.to_s.match?(/\A[0-9a-f]{40}(?:[0-9a-f]{24})?\z/)

        OpeningPublication.with_safe_path(root: @root, select_gh: false) do
          call(Configuration.resolve_source(root: @root, ref: @ref, candidate_commands: false).first.review)
        end
      rescue Shaka::Error, SystemCallError => e
        check('Reviewer availability', 'failed', "not probed: #{first_line(e.message)}")
      end

      def call(review)
        return check('Reviewer availability', 'degraded', 'not probed: repository seam is not healthy') unless review
        if startup_disabled?(review)
          return check('Reviewer availability', 'healthy', 'Startup probe disabled by review.startup_check.')
        end

        entries = selected_entries(Array(review['local_review_agents']))
        return check('Reviewer availability', 'degraded', 'No configured CLI reviewers to probe.') if entries.empty?

        probe_entries(with_machine_settings(entries))
      end

      private

      def startup_disabled?(review)
        @startup && !review.fetch('startup_check') { Defaults.fetch('review', 'startup_check') }
      end

      # Probe the model and effort a review would use, including what this machine fills in. A
      # malformed machine list stops review runs, so it stops the probe too.
      def with_machine_settings(entries)
        machine = Configuration::MachineReviewers.load(home: Dir.home)
        machine ? machine.fill_all(entries) : entries
      end

      def probe_entries(entries)
        distinct = entries.uniq { |entry| ReviewerSelection.identity(entry).downcase }
        results = distinct.map { |entry| probe(entry) }
        status = results.map(&:first).max_by { |value| SEVERITY.fetch(value) }
        check('Reviewer availability', status, results.map(&:last).join("\n    "), guidance: GUIDANCE)
      end

      def selected_entries(entries)
        ReviewerProbeSelection.select(entries, @reviewers)
      end

      def probe(entry)
        identity = ReviewerSelection.identity(entry).downcase
        label = "#{identity} model #{entry.fetch('model',
                                                 'CLI default')} effort #{entry.fetch('effort', 'CLI default')}"
        return ['degraded', "#{label}: unverified; unsupported CLI adapter."] unless
          ReviewerSelection::CLIS.include?(cli(entry))

        validate_settings!(identity, entry)
        result = launch(identity, entry)
        result ? failed_probe(label, result) : ['healthy', "#{label}: responded; not a completed review."]
      rescue Shaka::Error, SystemCallError => e
        ['failed', "#{label}: not completed: #{first_line(e.message)}"]
      end

      def cli(entry) = entry['cli'].to_s.strip.downcase

      def validate_settings!(identity, entry)
        OpenrouterReview.validate!(entry.transform_keys(&:to_sym)) if cli(entry) == 'openrouter'
        ReviewerSettings.refuse!(ReviewerSettings.notices(identity, model: entry['model'], effort: entry['effort']))
        raise Shaka::Error, 'model is required for Grok; not launched' if cli(entry) == 'grok' && !entry['model']
      end

      def failed_probe(label, result)
        detail = [result['failure_cause'], result.fetch('reason'), result['guidance']].compact.join('; ')
        detail += "; local diagnostic: #{result['diagnostic_path']}" if result['diagnostic_path']
        ['failed', "#{label}: #{detail}"]
      end

      def launch(identity, entry)
        validate_tempdir!
        Dir.mktmpdir('shaka-doctor-probe-') do |neutral|
          Tempfile.create(['shaka-doctor-probe-', '.txt']) do |report|
            run_probe(neutral, report.path, launch_options(identity, entry))
          end
        end
      end

      def launch_options(identity, entry)
        { reviewer: identity, model: entry['model'], effort: entry['effort'],
          timeout_seconds: @timeout, capture_usage: false }.compact
      end

      def run_probe(neutral, report, options)
        LocalReviewCli.new(options, root: neutral, report:, candidate_root: @root, path: @path).run(PROMPT)
      end

      def validate_tempdir!
        directory = File.realpath(Dir.tmpdir)
        raise Shaka::Error, 'Temporary reviewer directory is inside the candidate checkout' if
          directory == @root || directory.start_with?("#{@root}/")
      end
    end
  end
end
