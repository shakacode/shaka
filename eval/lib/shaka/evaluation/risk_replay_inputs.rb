# frozen_string_literal: true

require 'digest'
require 'open3'
require_relative '../../../../skills/shaka/lib/shaka/configuration'
require_relative '../../../../skills/shaka/lib/shaka/post_implementation/risk'
require_relative 'review_replay_fixture'

module Shaka
  module Evaluation
    # The inputs a risk replay reads outside its fixtures: each arm's committed policy and the tools that rated.
    module RiskReplayInputs
      CLIS = { 'claude-code' => 'claude', 'codex' => 'codex' }.freeze
      # Where an installed helper keeps the rating rubric, relative to its skill directory.
      RUBRIC = 'config/post-implementation-risk.md'

      module_function

      # Each arm's committed risk areas and threshold, read with the fixture's Git isolation, so a replacement
      # ref or redirected repository cannot substitute another policy for the recorded commit.
      def policy(source, ref)
        isolated_git do
          config = Configuration.trusted(root: source, ref:, candidate_commands: false)
          high, medium = PostImplementationRisk.areas(config)
          { 'high' => high, 'medium' => medium, 'max_risk' => PostImplementationRisk.max_risk(config) }
        end
      end

      def isolated_git
        saved = ReviewReplayFixture::GIT_ENVIRONMENT.keys.to_h { |name| [name, ENV.fetch(name, nil)] }
        ENV.update(ReviewReplayFixture::GIT_ENVIRONMENT)
        yield
      ensure
        ENV.update(saved)
      end

      # Each arm's helper supplies the rating rubric and report parser, and the provider CLI runs the model, so a
      # record names the CLI and, for each arm, its helper's revision and rubric; UNKNOWN when one cannot be read.
      def tools(helpers, host)
        { 'cli' => version(CLIS.fetch(host)), 'helpers' => helpers.transform_values { |helper| helper_tools(helper) } }
      end

      def helper_tools(helper)
        rubric = File.join(skill(helper), RUBRIC)
        { 'revision' => helper_revision(File.expand_path('../../..', File.dirname(helper))),
          'rubric' => File.file?(rubric) ? Digest::SHA256.file(rubric).hexdigest : 'UNKNOWN' }
      end

      # The rubric is the one file a rubric comparison may change. Any other difference between the two installed
      # copies, such as the report parser or the risk areas code, would be a second thing under test.
      def rubric_only!(helpers)
        changed = changed_files(*helpers.values_at(:baseline, :candidate))
        return if changed == [RUBRIC]
        raise ArgumentError, "The helpers hold the same #{RUBRIC}; nothing to compare" if changed.empty?

        others = (changed - [RUBRIC]).first(5).join(', ')
        raise ArgumentError, "The helpers may differ only in #{RUBRIC}; they also differ in #{others}"
      end

      # Every file one skill directory has that the other lacks or holds with different bytes.
      def changed_files(baseline, candidate)
        before, after = [baseline, candidate].map { |helper| files(skill(helper)) }
        (before.keys | after.keys).reject { |name| before[name] == after[name] }.sort
      end

      # The skill directory a helper at scripts/shaka runs from.
      def skill(helper) = File.expand_path('..', File.dirname(helper))

      def files(root)
        Dir.glob('**/*', File::FNM_DOTMATCH, base: root).sort.filter_map do |name|
          path = File.join(root, name)
          [name, Digest::SHA256.file(path).hexdigest] if File.file?(path)
        end.to_h
      end

      def helper_revision(root)
        revision, ok = capture('git', '-C', root, 'rev-parse', 'HEAD')
        return 'UNKNOWN' unless ok

        changes, = capture('git', '-C', root, 'status', '--porcelain')
        changes.empty? ? revision : "#{revision}+modified"
      end

      def version(cli)
        output, ok = capture(cli, '--version')
        ok ? output.lines.first.to_s.strip : 'UNKNOWN'
      end

      def capture(*command)
        output, status = Open3.capture2e(ReviewReplayFixture::GIT_ENVIRONMENT, *command)
        [output.strip, status.success?]
      rescue SystemCallError
        ['', false]
      end
    end
  end
end
