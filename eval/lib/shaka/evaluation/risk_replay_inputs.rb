# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'open3'
require 'rbconfig'
require_relative '../../../../skills/shaka/lib/shaka/configuration'
require_relative '../../../../skills/shaka/lib/shaka/local_review/process'
require_relative '../../../../skills/shaka/lib/shaka/post_implementation/risk'
require_relative 'review_replay_fixture'
require_relative 'review_replay_login'

module Shaka
  module Evaluation
    # Both commands use the same bank and verify the digest of the full case file.
    module RiskReplayBank
      module_function

      def rows(options)
        bytes = File.binread(bank_path(options[:bank]))
        options[:case_file] = Digest::SHA256.hexdigest(bytes)
        rows = bytes.each_line.map { |line| JSON.parse(line) }
        options[:positions] = rows.map { |row| row.fetch('id') }.each_with_index.to_h
        select_rows(rows, options[:case])
      end

      def select_rows(rows, id)
        validate(rows)
        raise ArgumentError, 'Duplicate risk case' unless rows.uniq { |row| row.fetch('id') }.size == rows.size

        rows.select! { |row| row.fetch('id') == id } if id
        raise ArgumentError, 'Unknown replay case' if rows.empty?

        rows
      end

      def validate(rows)
        rows.each do |row|
          raise ArgumentError, 'Invalid case ID' unless /\A[a-zA-Z0-9_-]+\z/.match?(row.fetch('id'))

          validate_ratings(row)
          commits = row.fetch_values('base', 'head')
          raise ArgumentError, 'Invalid case commits' unless commits.all?(ReviewReplayFixture::SHA)
        end
      end

      def check_commits(source, row)
        base, head = row.fetch_values('base', 'head')
        git = [ReviewReplayFixture::GIT_ENVIRONMENT, 'git', *ReviewReplayFixture::GIT_CONFIG, '-C', source]
        # Git ancestry checks peel annotated tags, but the fixture needs the literal commit IDs.
        types, ok = Open3.capture2e(*git, 'cat-file', '--batch-check=%(objecttype)', stdin_data: "#{base}\n#{head}\n")
        if ok.success? && types.lines(chomp: true) == %w[commit commit]
          ancestor, status = Open3.capture2e(*git, 'merge-base', base, head)
          return if status.success? && ancestor.strip == base
        end

        raise ArgumentError, "Missing or unrelated commits for #{row.fetch('id')}"
      end

      # Use the staged helper's packet contract and the checkpoint runner's content and packet byte limits.
      # Pass only the captured bytes through stdin, never a case-supplied path or executable argument.
      def check_packets(helper, packets)
        parser = File.join(RiskReplayInputs.skill(helper), 'lib/shaka/post_implementation/packet')
        check = 'packet = Shaka::PostImplementationPacket.build(JSON.parse(STDIN.read)); ' \
                'exit(JSON.generate(packet).bytesize <= 100_000)'
        packets.each do |id, bytes|
          if bytes.bytesize <= 1_000_000
            _, status = Open3.capture2e(RbConfig.ruby, '-rjson', "-r#{parser}", '-e', check, stdin_data: bytes)
            next if status.success?
          end
          raise ArgumentError, "Invalid checkpoint packet for #{id}"
        end
      end

      def validate_ratings(row)
        unless row['reference'].nil? || PostImplementationRisk::LEVELS.include?(row['reference'])
          raise ArgumentError, "Invalid reference for #{row.fetch('id')}"
        end
        return if row['published'].nil? || PostImplementationReport::RISK.include?(row['published'])

        raise ArgumentError, "Invalid published rating for #{row.fetch('id')}"
      end

      def bank_path(bank)
        raise ArgumentError, 'Unknown risk replay bank' if bank && !bank.match?(/\Av\d+\z/)

        path(bank ? "#{bank}.jsonl" : File.basename(RiskReplay::CASE_FILE))
      end

      def path(name)
        root = File.realpath(RiskReplay::CASES)
        file = File.realpath(name, root)
        return file if file.start_with?("#{root}/") && File.file?(file)

        raise ArgumentError, 'File outside the risk replay bank'
      end
    end

    # The inputs a risk replay reads outside its fixtures: each arm's committed policy and the tools that rated.
    module RiskReplayInputs
      CLIS = { 'claude-code' => 'claude', 'codex' => 'codex' }.freeze
      # Where an installed helper keeps the rating rubric, relative to its skill directory.
      RUBRIC = 'config/post-implementation-risk.md'
      # A copy carries no installation record, so its launcher would take `ruby` from PATH. Every call to a
      # copy names the Ruby running the replay instead.
      RUBY = { 'SHAKA_RUBY' => RbConfig.ruby }.freeze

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

      # The installed helper supplies the report parser and the provider CLI runs the model, so a record names
      # the helper's revision, as read before any copy was made, and the CLI; UNKNOWN when one cannot be read.
      # Both arms identify the rubric in their private snapshot.
      def tools(revision, host, staged = nil, directory: nil)
        tools = { 'helper' => revision, 'cli' => version(CLIS.fetch(host), directory) }
        staged ? tools.merge('rubrics' => staged.transform_values { |helper| rubric_digest(helper) }) : tools
      end

      def revision(helper) = helper_revision(File.expand_path('../../..', File.dirname(helper)))

      def rubric_digest(helper)
        path = File.join(skill(helper), RUBRIC)
        File.file?(path) ? Digest::SHA256.file(path).hexdigest : 'UNKNOWN'
      end

      # A rubric comparison runs two private copies of the installed skill, one per arm. The installed skill is
      # read once, into the baseline's copy; the candidate's copy is made from that one and given the new wording.
      # The wording is then the only difference, whatever an update or edit does to the installation meanwhile.
      def stage(helper, directory, rubric)
        baseline = copy(helper, skill(helper), File.join(directory, 'baseline'))
        plain!(skill(baseline))
        return runnable!(baseline:, candidate: baseline) unless rubric

        new_wording!(File.join(skill(baseline), RUBRIC), rubric)
        candidate = copy(helper, skill(baseline), File.join(directory, 'candidate'))
        File.binwrite(File.join(skill(candidate), RUBRIC), rubric)
        runnable!(baseline:, candidate:)
      end

      # Starts each copy once on a command that needs no reviewer. A state directory that cannot run programs,
      # such as one on a noexec volume, would otherwise fail each call only after its budget was reserved, which
      # blocks the shared budget until someone reconciles it.
      def runnable!(helpers)
        blocked = helpers.values.uniq.reject { |helper| starts?(helper) }
        return helpers if blocked.empty?

        raise ArgumentError, "The copied helper cannot run from the state directory: #{blocked.first}"
      end

      def starts?(helper)
        Open3.capture2e(RUBY, helper, 'help').last.success?
      rescue SystemCallError
        false
      end

      # Both wordings must be readable text and differ, or an arm would be paid for with no rating guidance.
      def new_wording!(installed, rubric)
        raise ArgumentError, "The helper holds no rubric at #{RUBRIC}" unless File.file?(installed)

        baseline = File.binread(installed)
        { 'The candidate rubric' => rubric, "The helper's rubric at #{RUBRIC}" => baseline }.each do |name, bytes|
          raise ArgumentError, "#{name} holds no words or is not UTF-8 text" unless text?(bytes)
        end
        raise ArgumentError, 'The candidate rubric matches the installed one; nothing to compare' if rubric == baseline
      end

      # A rubric has words: at least one letter or digit, which no kind of blank text has.
      def text?(bytes)
        text = bytes.dup.force_encoding(Encoding::UTF_8)
        text.valid_encoding? && text.match?(/[[:alnum:]]/)
      end

      # A copy keeps any link the installation holds, and writing the candidate's wording through one would
      # change the installation itself, so a linked skill is refused before anything is written.
      def plain!(root)
        links = Dir.glob('**/*', File::FNM_DOTMATCH, base: root).select { |name| File.symlink?(File.join(root, name)) }
        return if links.empty?

        raise ArgumentError,
              "The installed skill holds links, which a copy cannot isolate: #{links.first(5).join(', ')}"
      end

      # Copies a skill into package/skills/shaka, as an installation lays it out; returns the copy's helper.
      def copy(helper, source, package)
        target = File.join(package, 'skills/shaka')
        FileUtils.mkdir_p(File.dirname(target))
        FileUtils.cp_r(source, target)
        File.join(target, File.basename(File.dirname(helper)), File.basename(helper))
      end

      # The skill directory a helper at scripts/shaka runs from.
      def skill(helper) = File.expand_path('..', File.dirname(helper))

      def helper_revision(root)
        revision, ok = capture('git', '-C', root, 'rev-parse', 'HEAD')
        return 'UNKNOWN' unless ok

        changes, ok = capture('git', '-C', root, 'status', '--porcelain')
        return 'UNKNOWN' unless ok

        changes.empty? ? revision : "#{revision}+modified"
      end

      def version(cli, directory)
        cli = ReviewReplaySandbox.codex(ENV.fetch('PATH')) if cli == 'codex'
        output, _, status = Dir.mktmpdir('shaka-review-neutral-', directory) do |dir|
          env = ReviewReplayFixture::GIT_ENVIRONMENT.merge(ReviewReplayLogin::CREDENTIALS)
          LocalReviewProcess.capture([cli, '--version'], stdin_data: nil, chdir: dir, timeout: 5, env:)
        end
        status&.success? && output.valid_encoding? && !output.strip.empty? ? output.strip.lines.first.strip : 'UNKNOWN'
      rescue IOError, SystemCallError, LocalReviewProcess::CleanupError
        'UNKNOWN'
      end

      def capture(*command)
        output, _error, status = Open3.capture3(ReviewReplayFixture::GIT_ENVIRONMENT, *command)
        [output.strip, status.success?]
      rescue SystemCallError
        ['', false]
      end
    end
  end
end
