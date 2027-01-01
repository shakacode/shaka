# frozen_string_literal: true

require_relative 'cli_description_decisions_run'
require 'shaka/publication/verification_line'

module KeptSkillRevision
  # Issue #1797: an update that lost the skill list cannot quietly erase a published revision.
  def test_an_unknown_skill_revision_keeps_the_published_one_and_says_so
    @skill = { 'name' => 'rails', 'source' => 'example/app', 'revision' => 'c' * 40, 'phase' => 'implementation',
               'contribution' => 'Checked the route.', 'evidence' => 'agent-reported', 'corroboration' => nil }
    first, result = republish('')
    refute result.key?('skill_revisions_kept')

    @skill = @skill.merge('revision' => 'UNKNOWN', 'contribution' => 'Reworded.')
    second, result = republish(first)
    assert_includes second, "| rails | example/app | #{'c' * 40} | implementation | Reworded. |"
    assert_equal(['c' * 40], result.fetch('skill_revisions_kept').map { |record| record['revision'] })
  end
end

module EarlierVerificationLayouts
  def test_previous_verification_layouts_preserve_author_text
    folded = self.class::FOLD.sub('Evidence and limitations', 'Validation passed; local review completed at ccccccc')
    [self.class::LINE, folded].each do |result|
      old = "🤖 Codex\n\n## Summary\n\nChange\n\n## Intent\n\nReason\n\n## Verification\n\n#{result}\n\n" \
            "<details>\n<summary>Shaka settings used</summary>\n\nSettings\n\n</details>"
      published, = republish("Author text\n<!-- shaka:begin -->\n#{old}\n<!-- shaka:end -->")
      assert_includes published, 'Author text'
      assert_refused_examples(old) if result == folded
    end
  end

  def test_advice_stays_visible_without_becoming_evidence_or_replacing_external_scores
    scores = "## Council review\n\n| Reviewer | Score |\n| --- | --- |\n| Elm | 9/10 |"
    @summary = 'Advisory scores only. Reviewed commit, findings and cost are `UNKNOWN`.'
    first, = republish("#{prior_description}\n#{scores}")
    assert_includes first, "#{Shaka::VerificationLine::UNKNOWN}\n\n#{@summary}"

    @summary = 'Advisory council on `aaaaaaa` caught duplicate sends. A retry guard fixed them on `ccccccc`. ' \
               'We declined a second warning because the form already shows one. Cost is partial without Elm usage.'
    second, result = republish(first)
    assert_nil result['evidence_kept']
    assert_includes second.split('Evidence and limitations').first, "#{Shaka::VerificationLine::UNKNOWN}\n\n#{@summary}"
    assert_equal scores, second.split('<!-- shaka:end -->').last.strip
  end

  def test_a_failed_council_refresh_does_not_carry_an_earlier_review_forward
    previous = self.class::SHOWN.sub('ccccccc', 'aaaaaaa')
    old = prior_description('Formal council on `aaaaaaa`.').sub('**Validation and review:** UNKNOWN', previous)
    @summary = 'Formal council on `ccccccc` failed. Neither Elm nor Oak returned a report. ' \
               'Only `aaaaaaa` was reviewed. Cost is unknown.'
    body, result = republish(old)

    assert_nil result['evidence_kept']
    assert_includes body, "#{Shaka::VerificationLine::UNKNOWN}\n\n#{@summary}"
    refute_includes body, previous
  end

  private

  def assert_refused_examples(old)
    later = "<details>\n<summary>Notes</summary>\n\nExtra\n\n</details>"
    [old.sub('Validation passed; local review completed at ccccccc', 'Example'),
     "#{old.sub('</details>', '')}\n</details>", old.sub('</details>', later),
     old.delete_suffix('</details>') + later].each do |bad|
      refute attempt("<!-- shaka:begin -->\n#{bad}\n<!-- shaka:end -->").first
    end
  end

  def republish(existing, env: {})
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        out, error, status = run_description(dir, root:, env: env.merge('EXISTING_BODY' => existing), decisions: false)
        assert_predicate status, :success?, error
        return [File.read(File.join(dir, 'published.md')), JSON.parse(out)]
      end
    end
  end
end

# PR #998: a wording-only rewrite after an install update had nowhere to go but UNKNOWN.
class CliDescriptionKeptResultsTest < Minitest::Test
  include EarlierVerificationLayouts
  include KeptSkillRevision
  include RepositoryConfigTestHelpers
  include CliOpeningCheckFakes
  include CliDescriptionDecisionsRun

  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Rewording keeps verified results.'
  LINE = '**Validation and review:** `validate` passed (exit 0); local review by openai/codex at `ccccccc`.'
  # A description published before passes dropped their exit code shows the trimmed line on republish.
  SHOWN = LINE.sub(' (exit 0)', '')
  FOLD = "<details>\n<summary>Evidence and limitations</summary>\n\n#{LINE}\n\n</details>".freeze
  KEPT = 'not rechecked under the current Shaka or settings'

  def test_rewording_keeps_the_verified_line_and_reports_that_it_was_not_rechecked
    old = "🤖 Codex\n\n## Verification\n\nValidation passed; local review completed at ccccccc.\n\n" \
          "#{FOLD}\n\n## Shaka metrics\n\nUsage"
    published, result = republish("Author text\n<!-- shaka:begin -->\n#{old}\n<!-- shaka:end -->")

    assert_includes published, "#{SHOWN} Kept from this commit’s earlier description"
    assert_includes published, 'Author text'
    assert_includes result.fetch('evidence_kept'), KEPT
  end

  # The helper marks the line it writes, and the command reads that line back.
  def test_rewording_keeps_the_marked_line
    marker = Shaka::VerificationLine::MARKER
    marked = "## Verification\n\n#{marker}\n#{SHOWN}"
    published, result = republish("<!-- shaka:begin -->\n#{marked}\n<!-- shaka:end -->")

    assert_includes published, "#{marker}\n#{SHOWN} Kept from this commit’s earlier description"
    assert_includes result.fetch('evidence_kept'), KEPT
  end

  # https://github.com/shakacode/shaka/issues/1320: a summary worded like the line was kept as verified.
  def test_a_summary_worded_like_the_line_is_not_kept
    published, result = republish(prior_description(SHOWN))

    assert_includes published, Shaka::VerificationLine::UNKNOWN
    assert_nil result['evidence_kept']
  end

  def test_manual_delimiters_do_not_authorize_replacing_the_text
    published, error = attempt('<!-- shaka:begin -->nothing verified<!-- shaka:end -->')

    refute published
    assert_includes error, 'keeping all author text'
  end

  def test_a_description_without_a_verified_line_still_shows_unknown
    published, result = republish('nothing verified')

    assert_includes published, 'UNKNOWN: no validation or review results'
    refute_includes published, KEPT
    refute result.key?('evidence_kept')
  end

  # Issue #1344: a copied Verification section and fold ahead of the marked line stays UNKNOWN on republish.
  def test_a_copied_section_and_fold_republished_without_results_stays_unknown
    existing = "<!-- shaka:begin -->\n## Summary\n\nContext first.\n\n## Verification\n\n#{LINE}\n\n#{FOLD}\n\n" \
               "#{Shaka::VerificationLine::MARKER}\n#{Shaka::VerificationLine::UNKNOWN}\n<!-- shaka:end -->"
    second, result = republish(existing)

    assert_includes second, 'UNKNOWN: no validation or review results'
    refute_includes second, KEPT
    refute result.key?('evidence_kept')
  end

  # Issue #1344: a summary repeating the helper's setup gap sentence would have been kept as a gap.
  def test_a_summary_starting_with_the_setup_gaps_label_is_refused
    @summary = '**Setup gaps:** 1 of 2 configured reviewers completed; `anthropic` did not.'
    published, error = attempt('')

    refute published, 'a refused description publishes nothing'
    assert_includes error, 'verification.summary'
  end

  # PR #1301: without results, the line also names a published review that covers the head.
  def test_without_results_a_published_review_of_the_head_is_named
    url = 'https://github.com/owner/repo/pull/1#issuecomment-5'
    comment = { 'user' => { 'login' => 'agent' }, 'html_url' => url,
                'body' => "Review.\n\nREVIEWED #{'c' * 40} BY openai/codex EFFORT high FINDINGS 0\n" }
    published, = republish('', env: { 'PR_COMMENTS' => JSON.generate([comment]) })

    line = '**Validation and review:** Local validation result unavailable. ' \
           "A [local review](#{url}) of this revision is published, but its result was not passed in."
    assert_includes published, "#{line}\n\n"

    assert_nil republish(published).last['evidence_kept']
  end

  # Issue #1187: a later publication cannot quietly replace the plan-time recommendation.
  def test_a_changed_recommendation_keeps_the_recorded_one_and_says_so
    entry = { 'head' => 'b' * 40, 'workflow' => '`1.0.0` (commit unknown)', 'requested' => 'Not specified',
              'recommended' => 'claude-opus-5-5 / high', 'active' => 'gpt-5.6-terra / medium' }
    marker = "<!-- shaka:provenance #{JSON.generate('entries' => [entry], 'omitted' => 0)} -->"
    published, result = republish(prior_description(marker))

    assert_includes published, '| Recommended model / effort | claude-opus-5-5 / high |'
    assert_includes result.fetch('recommendation_kept'), 'claude-opus-5-5 / high'
  end

  private

  # Returns the published body, or nil, and the command's error output.
  def attempt(existing)
    with_repository do |root|
      commit(root)
      Dir.mktmpdir do |dir|
        _, error, status = run_description(dir, root:, env: { 'EXISTING_BODY' => existing }, decisions: false)
        refute_predicate status, :success?
        published = File.join(dir, 'published.md')
        return [(File.read(published) if File.exist?(published)), error]
      end
    end
  end

  def description_content
    content = super
    content['verification'] = content['verification'].merge('summary' => @summary) if @summary
    content['skills_used'] = [@skill] if @skill
    content
  end

  def fake_gh = DESCRIPTION_GH
end
