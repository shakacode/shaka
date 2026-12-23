# frozen_string_literal: true

require_relative 'support/post_implementation_fixture'
require 'shaka/opening_publication'
require 'shaka/configuration'

# A trusted commit with every source a reviewer prompt can draw on, and a change that touches lib/.
module PromptShowFixture
  include PostImplementationFixture

  REPLACEMENT = { 'replacement_prompt_file' => '.agents/review-prompt.md' }.freeze

  private

  def write_trusted_files(root, review)
    super
    { 'AGENTS.md' => "Root criteria\n", 'lib/AGENTS.md' => "Lib criteria\n", 'docs/AGENTS.md' => "Docs criteria\n",
      '.agents/shaka/instructions/review.md' => "Added review rule\n",
      '.agents/shaka/instructions/checkpoint.md' => "Added checkpoint rule\n" }.each do |path, text|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), text)
    end
  end

  def with_change(review = REPLACEMENT)
    Dir.mktmpdir('shaka-prompt-show') do |root|
      Dir.mktmpdir('shaka-prompt-show-cli') do |bin|
        base = trusted_commit(root, review, true)
        File.write(File.join(root, 'lib.rb'), "puts 1\n")
        FileUtils.mkdir_p(File.join(root, 'lib'))
        File.write(File.join(root, 'lib/a.rb'), "puts 2\n")
        commit!(root, 'change lib')
        yield root, base, git!(root, 'rev-parse', 'HEAD').strip, bin
      end
    end
  end

  def show(root, *)
    output, error, status = Open3.capture3(*COMMAND, 'prompt', 'show', *, '--root', root, '--format', 'json')
    assert_predicate status, :success?, "#{output}\n#{error}"
    JSON.parse(output)
  end

  # The shown sections must reproduce the sent prompt exactly, each placeholder standing for whatever it replaced.
  def assert_reproduces(sent, document)
    pattern = document.fetch('sections').map do |section|
      section.fetch('source').start_with?('placeholder:') ? '.*?' : Regexp.escape(unmarked(section.fetch('text')))
    end
    assert_match(/\A#{pattern.join}\z/m, unmarked(sent))
  end

  def seam(review) = super(review.except('pr_description')).merge(review.slice('pr_description'))

  def opening_sources(base)
    setting = 'pr_description.opening_check.replacement_prompt_file'
    ["replacement .agents/codex-prompt.md@#{base} (#{setting})", 'built-in: data rule',
     'placeholder: first paragraph of the PR description summary', 'built-in: description prose rule',
     'placeholder: visible Intent and Verification prose; a walkthrough omits this and the rule above it']
  end

  def unmarked(text) = text.gsub(/\h{32}/, 'MARKER')
  def shown_text(document) = document.fetch('sections').map { |section| section.fetch('text') }.join
  def sources(document) = document.fetch('sections').map { |section| section.fetch('source') }
  def sent_prompt(root) = JSON.parse(File.read(File.join(root, 'trace.json'))).fetch('prompt')

  # A commit on another branch whose settings drop the replacement prompt.
  def preview_commit(root, review)
    git!(root, 'switch', '--quiet', '-c', 'settings-preview')
    File.write(File.join(root, '.agents/shaka/config.yml'), YAML.dump(seam(review)))
    commit!(root, 'preview settings')
    git!(root, 'rev-parse', 'HEAD').strip.tap { git!(root, 'switch', '--quiet', '-') }
  end

  def review_prompt_sent(root, base, head, bin)
    fake_codex(bin, head)
    output, error, status = run_review(root, base, head, bin)
    assert_predicate status, :success?, "#{output}\n#{error}"
    File.unlink(JSON.parse(output).fetch('report'))
    sent_prompt(root)
  end
end

# `prompt show` prints what each reviewer receives, built by the code that sends it.
class PromptShowTest < Minitest::Test
  include PromptShowFixture

  def test_the_code_review_prompt_matches_what_review_run_sends
    with_change do |root, base, head, bin|
      sent = review_prompt_sent(root, base, head, bin)
      document = show(root, 'review', '--ref', base, '--head', head, '--base', base, '--reviewer', 'codex')

      assert_reproduces(sent, document)
      assert_includes sources(document), "replacement .agents/review-prompt.md@#{base} (review.replacement_prompt_file)"
      assert_includes sources(document), "AGENTS.md lib/AGENTS.md@#{base}"
      refute_includes sources(document), "AGENTS.md docs/AGENTS.md@#{base}"
    end
  end

  def test_the_checkpoint_prompt_matches_what_the_checkpoint_sends
    with_change({}) do |root, base, head, bin|
      fake_checkpoint(bin, head)
      result, status = run_checkpoint(root, base, head, bin)
      assert_predicate status, :success?, result.to_s

      document = show(root, 'checkpoint', '--ref', base, '--head', head, '--base', base)
      assert_reproduces(sent_prompt(root), document)
      assert_includes sources(document), "custom instructions .agents/shaka/instructions/checkpoint.md@#{base}, " \
                                         'after the built-in precedence note'
    end
  end

  # With no opening reviewer configured, the check returns the exact prompt a model would receive.
  def test_the_opening_prompt_matches_what_the_opening_check_sends
    opening = { 'pr_description' => { 'opening_check' => { 'replacement_prompt_file' => '.agents/codex-prompt.md' } } }
    with_change(opening) do |root, base, _head, _bin|
      result = Shaka::OpeningPublication.new(root:, ref: base)
                                        .call("Opens the repository.\n", prose: 'Why: it was closed.')
      assert_equal 'host_check', result.fetch('status'), result.to_s

      document = show(root, 'opening', '--ref', base)
      assert_reproduces(result.fetch('prompt'), document)
      assert_equal opening_sources(base), sources(document)
    end
  end

  def test_without_a_change_nested_criteria_are_listed_and_not_shown_as_sent
    with_change do |root, base, _head, _bin|
      document = show(root, 'review', '--ref', base, '--reviewer', 'codex')

      assert_includes sources(document), "AGENTS.md AGENTS.md@#{base}"
      refute(sources(document).any? { |source| source.include?('lib/AGENTS.md') })
      assert_equal ['docs/AGENTS.md is added when a change touches docs/',
                    'lib/AGENTS.md is added when a change touches lib/'], document.fetch('notes')
    end
  end

  def test_a_local_draft_shows_working_tree_edits_and_labels_every_section
    with_change do |root, base, _head, _bin|
      File.write(File.join(root, '.agents/shaka/instructions/review.md'), "Draft review rule\n")
      document = show(root, 'review', '--local', '--reviewer', 'codex')

      assert(sources(document).all? { |source| source.start_with?('untrusted draft: ') })
      assert_includes shown_text(document), 'Draft review rule'
      refute_equal base, document.fetch('settings_ref')
      assert_includes git!(root, 'status', '--porcelain'), '.agents/shaka/instructions/review.md'
    end
  end

  # A tracked file stays in the draft even when an ignore rule matches it.
  def test_a_local_draft_keeps_tracked_files_that_match_ignore_rules
    with_change do |root, _base, _head, _bin|
      File.write(File.join(root, '.gitignore'), "AGENTS.md\n")
      document = show(root, 'review', '--local', '--reviewer', 'codex')

      assert_includes shown_text(document), 'Root criteria'
    end
  end

  def test_a_local_draft_keeps_a_newly_staged_ignored_file
    with_change do |root, _base, _head, _bin|
      File.write(File.join(root, '.gitignore'), "extra/\n")
      FileUtils.mkdir_p(File.join(root, 'extra'))
      File.write(File.join(root, 'extra/AGENTS.md'), "Extra criteria\n")
      git!(root, 'add', '--force', 'extra/AGENTS.md')

      notes = show(root, 'review', '--local', '--reviewer', 'codex').fetch('notes')
      assert_includes notes, 'extra/AGENTS.md is added when a change touches extra/'
    end
  end

  def test_a_disabled_checkpoint_reports_that_no_prompt_is_sent
    with_change('checkpoint' => { 'enabled' => false }) do |root, base, _head, _bin|
      document = show(root, 'checkpoint', '--ref', base)

      refute document.fetch('enabled')
      assert_empty document.fetch('sections')
    end
  end

  def test_requests_without_one_settings_source_or_with_half_a_change_are_refused
    with_change do |root, base, head, _bin|
      [['--ref', base, '--local'], [], ['--ref', base, '--head', head], ['--ref', 'main']].each do |arguments|
        _, error, status = Open3.capture3(*COMMAND, 'prompt', 'show', 'review', '--root', root, *arguments)
        refute_predicate status, :success?, arguments.join(' ')
        assert_match(/--ref|--local|--head/, error)
      end
    end
  end
end

# The settings a view reads: a selected preview, and the reviewer the settings list first.
class PromptShowSettingsTest < Minitest::Test
  include PromptShowFixture

  # Reviewers read a selected preview's settings, so the report names that commit, not --ref.
  def test_a_settings_preview_is_reported_as_the_settings_source
    with_change do |root, base, _head, _bin|
      preview = preview_commit(root, {})
      Shaka::Configuration::SettingsPreview.new(root:).start(preview)
      document = show(root, 'review', '--ref', base, '--reviewer', 'codex')

      assert_equal [preview, base, true], document.values_at('settings_ref', 'criteria_ref', 'settings_preview')
      refute(sources(document).any? { |source| source.start_with?('replacement ') })
      assert_includes sources(document), "AGENTS.md AGENTS.md@#{base}"
    end
  end

  def test_the_opening_view_reads_the_prompt_a_settings_preview_names
    with_change do |root, base, _head, _bin|
      opening = { 'opening_check' => { 'replacement_prompt_file' => '.agents/codex-prompt.md' } }
      preview = preview_commit(root, { 'pr_description' => opening })
      Shaka::Configuration::SettingsPreview.new(root:).start(preview)
      document = show(root, 'opening', '--ref', base)

      assert_equal preview, document.fetch('settings_ref')
      assert_includes sources(document).first, "replacement .agents/codex-prompt.md@#{preview}"
      assert_includes shown_text(document), 'Codex-only instructions'
    end
  end

  def test_the_review_view_defaults_to_the_first_configured_reviewer
    agents = [{ 'provider' => 'openai', 'model_family' => 'codex' },
              { 'provider' => 'anthropic', 'model_family' => 'claude' }]
    with_change('local_review_agents' => agents) do |root, base, _head, _bin|
      assert_includes show(root, 'review', '--ref', base).fetch('sections').first.fetch('text'),
                      'REVIEWER: codex'
    end
  end

  def test_the_review_view_asks_for_a_reviewer_when_none_is_configured
    with_change do |root, base, _head, _bin|
      _, error, status = Open3.capture3(*COMMAND, 'prompt', 'show', 'review', '--root', root, '--ref', base)

      refute_predicate status, :success?
      assert_includes error, 'pass --reviewer CLI[/MODEL]'
    end
  end
end

# Requests for the complete prompt, for a reviewer Shaka will not launch.
module FilledPromptFixture
  include PromptShowFixture

  FINDING = { 'id' => 'F1', 'summary' => 'Exit code is wrong', 'class' => 'defect', 'disposition' => 'dismissed',
              'note' => 'Private reasoning' }.freeze

  private

  def filled_arguments(root, base, head, *extra)
    ['prompt', 'show', 'review', '--filled', '--root', root, '--ref', base, '--head', head, '--base', base,
     '--reviewer', 'codex', *extra]
  end

  def filled(...)
    output, error, status = Open3.capture3(*COMMAND, *filled_arguments(...), binmode: true)
    assert_predicate status, :success?, "#{output}\n#{error}"
    output.force_encoding(Encoding::UTF_8)
  end

  def refused(*arguments)
    output, error, status = Open3.capture3(*COMMAND, *arguments)
    refute_predicate status, :success?, arguments.join(' ')
    assert_empty output
    error
  end

  # Swaps the one paragraph that differs: a launched reviewer is told where its checkout or export is.
  def without_source_paragraph(prompt)
    text = unmarked(prompt)
    assert_equal 1, text.scan(/^SUPPORTING SOURCE DATA: .*$/).size
    text.sub(/^SUPPORTING SOURCE DATA: .*$/, 'SOURCE')
  end

  def assert_same_but_source(sent, shown)
    assert_equal without_source_paragraph(sent), without_source_paragraph(shown)
  end

  def write_private(directory, name, text) = File.join(directory, name).tap { |path| File.write(path, text) }

  def round(directory, head, findings: nil, count: 1)
    report = write_private(directory, "report-#{head}.md",
                           "One finding\nREVIEWED #{head} BY codex PROVIDER openai EFFORT UNKNOWN FINDINGS #{count}\n")
    { 'head' => head, 'reviewer' => { 'cli' => 'codex', 'provider' => 'openai' }, 'report' => report,
      'findings' => findings }.compact
  end

  # The rounds file a person or agent writes from `review check` results, without `review run`.
  def rounds_file(directory, *rounds) = write_private(directory, 'rounds.json', JSON.generate('rounds' => rounds))

  # A commit adding one file on top of another commit, off the current branch.
  def commit_on(root, parent, name)
    git!(root, 'switch', '--quiet', '--detach', parent)
    File.write(File.join(root, name), "puts 4\n")
    commit!(root, "add #{name}")
    git!(root, 'rev-parse', 'HEAD').strip
  end

  def contents(directory)
    Dir.children(directory).sort.to_h { |name| [name, File.binread(File.join(directory, name))] }
  end

  # The prompt `review run` gives the reviewer for the same request.
  def sent_with(root, base, head, bin, *)
    fake_codex(bin, head)
    output, error, status = run_review(root, base, head, bin, *)
    assert_predicate status, :success?, "#{output}\n#{error}"
    sent_prompt(root)
  end

  # A change whose first commit was reviewed and triaged, and whose second is due a review.
  def with_reviewed_change
    with_change do |root, base, head, bin|
      ledger = { 'base' => base, 'rounds' => [round(bin, head, findings: [FINDING])] }
      yield root, base, next_commit(root), bin, write_private(bin, 'ledger.json', JSON.generate(ledger))
    end
  end

  def next_commit(root)
    File.write(File.join(root, 'lib.rb'), "puts 3\n")
    commit!(root, 'fix the finding')
    git!(root, 'rev-parse', 'HEAD').strip
  end
end

# `prompt show review --filled` against the prompt `review run` sends for the same change.
class FilledPromptTest < Minitest::Test
  include FilledPromptFixture

  def test_the_filled_prompt_is_what_review_run_sends_except_the_source_paragraph
    with_change do |root, base, head, bin|
      goal = write_private(bin, 'goal.md', "Make lib print 2\n")
      shown = filled(root, base, head, '--description-file', goal)

      assert_same_but_source(sent_with(root, base, head, bin, '--description-file', goal), shown)
      ['Make lib print 2', 'Added review rule', 'Lib criteria', '+puts 2'].each { |text| assert_includes shown, text }
      refute_match(/<diff |<HEAD>|placeholder/, shown)
    end
  end

  def test_the_source_paragraph_names_no_checkout_or_export_for_any_reviewer
    with_change do |root, base, head, _bin|
      %w[claude agy codex opencode/anthropic/claude-opus-5-5].each do |reviewer|
        paragraph = filled(root, base, head, '--reviewer', reviewer)[/^SUPPORTING SOURCE DATA: .*$/]

        assert_includes paragraph, "pinned commit #{head}", reviewer
        assert_includes paragraph, 'use read-only Git reads against that commit', reviewer
        assert_includes paragraph, 'do not execute candidate code', reviewer
        refute_match(/export|Checkout path|#{Regexp.escape(File.realpath(root))}/, paragraph, reviewer)
      end
    end
  end

  def test_earlier_findings_match_what_a_ledger_run_sends
    with_reviewed_change do |root, base, fixed, bin, ledger|
      shown = filled(root, base, fixed, '--ledger', ledger)
      assert_same_but_source(sent_with(root, base, fixed, bin, '--ledger', ledger), shown)
      ['- [F1] defect: Exit code is wrong (Dismissed)', 'fix the finding'].each { |text| assert_includes shown, text }
      refute_includes shown, 'Private reasoning'
    end
  end

  # No lock, attempt log, or running mark appears, and no recorded byte changes.
  def test_reading_earlier_findings_leaves_the_ledger_directory_untouched
    with_reviewed_change do |root, base, fixed, bin, ledger|
      before = contents(bin)
      filled(root, base, fixed, '--ledger', ledger)

      assert_equal before, contents(bin)
    end
  end

  def test_the_json_report_names_what_a_published_round_records
    with_change do |root, base, head, _bin|
      document = JSON.parse(filled(root, base, head, '--effort', 'high', '--format', 'json'))

      assert_equal [head, base, 'high'], document.values_at('head', 'criteria_ref', 'effort')
      assert_equal 'review.replacement_prompt_file .agents/review-prompt.md + .agents/shaka/instructions/review.md',
                   document.fetch('prompt_source')
      assert_includes document.fetch('sources'), "AGENTS.md lib/AGENTS.md@#{base}"
    end
  end

  # The closing line the prompt asks for is the one `review check` accepts.
  def test_a_report_that_follows_the_prompt_passes_review_check
    with_change do |root, base, head, bin|
      closing = filled(root, base, head, '--effort', 'high')[/^REVIEWED .*FINDINGS <n>$/]
      report = write_private(bin, 'report.md', "No findings\n#{closing.sub('<n>', '0')}\n")
      output, = Open3.capture3(*COMMAND, 'review', 'check', '--head', head, '--reviewer', 'codex', '--report', report)

      assert_equal %w[reported host_report], JSON.parse(output).values_at('status', 'evidence')
      assert_includes closing, 'EFFORT high'
    end
  end

  def test_a_diff_that_is_not_utf8_is_printed_unchanged_and_still_reported
    with_change do |root, base, _head, _bin|
      File.binwrite(File.join(root, 'latin.txt'), "caf\xE9\n".b)
      commit!(root, 'add latin text')
      head = git!(root, 'rev-parse', 'HEAD').strip

      assert_includes filled(root, base, head).b, "+caf\xE9\n".b
      assert_equal head, JSON.parse(filled(root, base, head, '--format', 'json')).fetch('head')
    end
  end
end

# What the filled prompt refuses, before it prints anything.
class FilledPromptRefusalTest < Minitest::Test
  include FilledPromptFixture

  def around(arguments, flag)
    [arguments.take_while { |argument| argument != flag }, arguments.drop(arguments.index(flag) + 2)]
  end

  def test_every_commit_and_the_reviewer_must_be_named_exactly
    with_change do |root, base, head, _bin|
      { '--ref' => 'main', '--head' => 'HEAD', '--base' => base[0, 12], '--reviewer' => '' }.each do |flag, loose|
        before, after = around(filled_arguments(root, base, head), flag)
        assert_includes refused(*before, flag, loose, *after), flag
        assert_includes refused(*before, *after), "#{flag} is required"
      end
    end
  end

  # Git resolves a tag object in a diff, but the report would then attest to the tag, not the commit.
  def test_a_tag_object_is_not_a_commit
    with_change do |root, base, head, _bin|
      git!(root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com', 'tag', '-a', 'v1', '-m', 'v1', head)
      tag = git!(root, 'rev-parse', 'v1').strip

      refute_equal head, tag
      assert_includes refused(*filled_arguments(root, base, tag)), '--head must be a full commit SHA'
    end
  end

  def test_filled_only_options_and_drafts_are_refused_elsewhere
    with_change do |root, base, head, bin|
      goal = write_private(bin, 'goal.md', "Goal\n")
      assert_includes refused('prompt', 'show', 'review', '--root', root, '--ref', base, '--description-file', goal),
                      '--description-file requires --filled'
      assert_includes refused('prompt', 'show', 'checkpoint', '--root', root, '--ref', base, '--filled'),
                      'only with prompt show review'
      assert_includes refused(*filled_arguments(root, base, head, '--local')), '--ref SHA and --local'
    end
  end

  def test_a_round_without_recorded_findings_is_refused_for_a_later_commit
    with_change do |root, base, head, bin|
      unrecorded = rounds_file(bin, round(bin, head))

      assert_includes refused(*filled_arguments(root, base, next_commit(root), '--ledger', unrecorded)),
                      "Record round 1's findings"
      # A reviewer joining the same commit does not wait for its siblings' findings.
      refute_includes filled(root, base, head, '--ledger', unrecorded), 'PRIOR ROUNDS'
    end
  end

  # `review run` refuses this too: a late reviewer would read what the others found.
  def test_a_commit_whose_findings_are_recorded_takes_no_new_reviewer
    with_change do |root, base, head, bin|
      recorded = rounds_file(bin, round(bin, head, findings: [FINDING]))

      assert_includes refused(*filled_arguments(root, base, head, '--ledger', recorded)), 'already recorded'
    end
  end

  # Another branch's findings would otherwise read as this change's own history.
  def test_a_ledger_from_another_base_or_branch_is_refused
    with_reviewed_change do |root, base, fixed, bin, ledger|
      git!(root, 'switch', '--quiet', '--detach', base)
      unrelated = next_commit(root)
      assert_includes refused(*filled_arguments(root, base, unrelated, '--ledger', ledger)), 'does not build on'

      other_base = write_private(bin, 'other.json', File.read(ledger).sub(base, fixed))
      assert_includes refused(*filled_arguments(root, base, fixed, '--ledger', other_base)), "uses base #{fixed}"
    end
  end

  # The newest round belongs to this change, so only a check of every round finds the older stray.
  def test_an_older_round_or_fix_from_another_branch_is_refused
    with_reviewed_change do |root, base, fixed, bin, _ledger|
      head = git!(root, 'rev-parse', "#{fixed}~1").strip
      stray = commit_on(root, base, 'stray.rb')
      [round(bin, stray, findings: [FINDING]),
       round(bin, base, findings: [FINDING.merge('disposition' => 'fixed', 'commit' => stray)])].each do |older|
        rounds = rounds_file(bin, older, round(bin, head, count: 0))
        assert_includes refused(*filled_arguments(root, base, fixed, '--ledger', rounds)),
                        "#{fixed} does not build on #{stray}"
      end
    end
  end

  def test_a_fix_the_commit_does_not_hold_is_refused
    with_change do |root, base, head, bin|
      finding = FINDING.merge('disposition' => 'fixed', 'commit' => next_commit(root))
      rounds = rounds_file(bin, round(bin, head, findings: [finding]))
      other = commit_on(root, head, 'other.rb')

      assert_includes refused(*filled_arguments(root, base, other, '--ledger', rounds)), 'does not build on'
    end
  end

  def test_a_missing_or_malformed_ledger_is_refused
    with_change do |root, base, head, bin|
      { File.join(bin, 'absent.json') => 'does not exist',
        write_private(bin, 'bad.json', '{') => 'not valid JSON' }.each do |path, reason|
        assert_includes refused(*filled_arguments(root, base, head, '--ledger', path)), reason
      end
    end
  end
end

# Trusted settings that keep files from local reviewers, whom a filled prompt cannot confine.
class FilledPromptExclusionTest < Minitest::Test
  include FilledPromptFixture

  def test_excluded_paths_are_refused_even_for_a_reviewer_shaka_can_confine
    with_change('local_excluded_paths' => ['config/credentials.yml']) do |root, base, head, _bin|
      error = refused(*filled_arguments(root, base, head))

      assert_includes error, 'review.local_excluded_paths is set'
      assert_includes error, 'shaka review run'
      assert_includes error, '--allow-excluded-paths'
    end
  end

  # The user accepts what the reviewer's own checkout holds; the prompt still carries none of it.
  def test_the_override_keeps_excluded_contents_out_of_the_prompt
    with_change('local_excluded_paths' => ['lib/a.rb']) do |root, base, head, _bin|
      shown = filled(root, base, head, '--allow-excluded-paths')

      assert_includes shown, 'EXCLUDED FILES: The repository keeps these paths out of this review: ["lib/a.rb"]'
      assert_includes shown, '+puts 1'
      refute_includes shown, '+puts 2'
    end
  end

  def test_the_override_still_refuses_excluded_contents_moved_to_another_path
    with_change('local_excluded_paths' => ['lib/a.rb']) do |root, base, head, _bin|
      git!(root, 'mv', 'lib/a.rb', 'lib/b.rb')
      commit!(root, 'move the excluded file')
      moved = git!(root, 'rev-parse', 'HEAD').strip

      assert_includes refused(*filled_arguments(root, head, moved, '--ref', base, '--allow-excluded-paths')),
                      'moves or copies a file'
    end
  end
end
