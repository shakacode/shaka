# frozen_string_literal: true

require_relative '../configuration'
require_relative '../prompt_section'
require_relative '../repository_config/excluded_paths'

module Shaka
  # Keeps the paths trusted settings name out of everything a local reviewer receives.
  module LocalReviewExclusions
    LABEL = RepositoryConfig::ExcludedPaths::LABEL
    # Claude's file tools stay in the export, a launch check proves Codex's sandbox does, and
    # OpenRouter receives only the prompt. No other adapter is known to hold the boundary.
    CONFINED = %w[anthropic/claude openai/codex deepseek/openrouter].freeze
    # Claude's other built-in tools can message another session or change worktree.
    CLAUDE_TOOLS = %w[--tools Read,Grep,Glob].freeze
    CODEX_COVERAGE = 'Read-only file lookup in an export of the reviewed commit, the only repository files a ' \
                     'launch check let Codex open; actual inspection coverage is UNKNOWN. Git history and test ' \
                     'execution are unavailable.'

    private

    # The trusted commit always counts, so a settings preview can add paths but not drop them.
    def excluded_paths = @excluded_paths ||= listed_paths([effective_review, trusted_review])

    def listed_paths(reviews) = reviews.compact.flat_map { |review| RepositoryConfig::ExcludedPaths.from(review) }.uniq

    # Without a trusted commit no list applies. The base may be older than the list or come from another
    # branch, so a list found here only stops the review and never stands in for the trusted one.
    def require_exclusion_source!
      return if @options[:criteria_ref] || listed_paths(untrusted_reviews(@options[:base])).empty?

      raise Shaka::Error, "#{LABEL} is set, so the review needs its trusted list. Pass --criteria-ref with the " \
                          'full commit SHA of the live default branch.'
    end

    # The review settings at the base and each remote's last-fetched default branch, and any individual ones.
    def untrusted_reviews(base)
      capture(git_executable, '-C', root, 'rev-list', '--no-walk', base) # Names a base that was never fetched.
      defaults = capture(git_executable, '-C', root, 'for-each-ref', '--format=%(objectname)', 'refs/remotes/*/HEAD')
      shared = [base, *defaults.split].uniq.filter_map { |ref| trusted_review_settings(ref) if trusted_seam?(ref) }
      [*shared, individual_settings(base)]
    end

    def exclusions? = excluded_paths.any?

    def excluded_path?(path) = excluded_paths.any? { |excluded| covers?(excluded, path) }

    # Compared as bytes, because Git path names need not be UTF-8. A directory covers its files.
    def covers?(excluded, path) = path.b == excluded.b || path.b.start_with?("#{excluded}/".b)

    def enforce_exclusions!
      require_exclusion_source!
      return unless exclusions?

      unless CONFINED.include?(reviewer)
        raise Shaka::Error, "#{LABEL} is set, and Shaka cannot keep those files from #{reviewer}. " \
                            "Choose one of: #{CONFINED.join(', ')}."
      end
      refuse_moved_content!
      @options[:claude_tools] = CLAUDE_TOOLS
    end

    # A move or copy would carry an excluded file's contents into the diff under an allowed name.
    def refuse_moved_content!
      moved = changed_files.find do |status, source, target|
        target && excluded_path?(source) != excluded_path?(target) &&
          (status.start_with?('R') || excluded_path?(source))
      end
      return unless moved

      raise Shaka::Error, "This change moves or copies a file across the #{LABEL} boundary " \
                          "(#{moved.last(2).map(&:inspect).join(' to ')}), so its contents would reach the " \
                          'reviewer. Exclude both paths on the default branch, or have a person review the change.'
    end

    # Status, path, and for a rename or copy its new path. -l0 lifts the limit that would hide some moves.
    def changed_files
      @changed_files ||= begin
        fields = capture(git_executable, '-C', root, 'diff', '--no-ext-diff', '--name-status', '-z', '--find-renames',
                         '--find-copies-harder', '-l0', "#{@options[:base]}...#{head}", '--').split("\0")
        files = []
        files << fields.shift(fields.first.match?(/\A[RC]/) ? 3 : 2) until fields.empty?
        files
      end
    end

    # The trusted entries this change edits. A branch chooses its own file names, so those stay out of the
    # prompt's instructions and the published coverage.
    def changed_exclusions
      paths = changed_files.flat_map { |_, *names| names }
      excluded_paths.select { |excluded| paths.any? { |path| covers?(excluded, path) } }
    end

    # Git applies an exclusion to the whole diff when no other path is given.
    def exclusion_pathspecs = excluded_paths.map { |path| ":(top,exclude,literal)#{path}" }

    # Trusted instructions enter the prompt whole, so a file cannot be both.
    def refuse_excluded_instructions!(path)
      raise Shaka::Error, "#{path} holds review instructions and is also in #{LABEL}; remove it from one." if
        path && excluded_path?(path)
    end

    # The check sees the file a link resolves to, because that file's contents enter the prompt.
    def prompt_access
      { executable: git_executable, capture: method(:capture), resolver: method(:bounded_git),
        check: method(:refuse_excluded_instructions!) }
    end

    def source_context(marker)
      return super unless exclusions?

      changed = changed_exclusions
      edits = changed.empty? ? '' : " This change also edits files under #{changed.to_json}."
      text = "EXCLUDED FILES: The repository keeps these paths out of this review: #{excluded_paths.to_json}. " \
             "They are missing from the diff and the source.#{edits} Do not look for them, guess their contents, " \
             "or report their absence as a defect.\n\n"
      [*super, PromptSection.new("built-in: files #{LABEL} leaves out", text)]
    end

    def coverage
      return super unless exclusions?

      "#{reviewer == 'openai/codex' ? CODEX_COVERAGE : super} #{exclusion_coverage}"
    end

    # Stated from the diff and settings, so it appears even when the reviewer's report omits it.
    def exclusion_coverage
      return unless exclusions?

      ["Not reviewed, by #{LABEL}: #{public_names(excluded_paths)}.", changed_gap, unmatched_gap].compact.join(' ')
    end

    def changed_gap
      changed = changed_exclusions
      "Coverage gap: this change edits excluded files no reviewer saw, under #{public_names(changed)}." if changed.any?
    end

    # A misspelled path protects nothing, so it must not read as protection.
    def unmatched_gap
      unmatched = excluded_paths.reject { |path| [@options[:base], head].any? { |commit| tracked?(commit, path) } }
      return if unmatched.empty?

      "Excluded paths that match no tracked file, so they protect nothing: #{public_names(unmatched)}."
    end

    def tracked?(commit, path)
      !capture(git_executable, '-C', root, '--literal-pathspecs', 'ls-tree', '--full-tree', '-z', commit, '--',
               path).empty?
    end

    # Coverage is published, and individual settings and settings previews are private to their owner.
    def public_names(paths)
      return "#{paths.size} named in private settings" if @individual_review || preview_ref

      paths.map { |path| path.scrub.inspect }.join(', ')
    end
  end
end
