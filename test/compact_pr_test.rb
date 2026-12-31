# frozen_string_literal: true

require_relative 'comments_fixture'
require 'shaka/compact_pr'
require_relative 'support/in_process_cli'
require_relative 'support/fake_command'
require_relative 'post_implementation_summary_test'

module CompactPrFixtures
  include CommentsFixture

  # Only allow queries, GETs and check listings. A write must fail this command.
  GH = <<~'RUBY'
    require 'json'
    raise if ARGV.include?('--method') && !ARGV.include?('GET') && ARGV[1] != 'graphql'
    case ARGV.first(2)
    when %w[api graphql]
      query = JSON.parse($stdin.read).fetch('query')
      raise unless query.strip.start_with?('query')
      pull = { headRefOid: 'a' * 40, baseRefName: 'main', state: 'OPEN', reviewDecision: 'CHANGES_REQUESTED',
               reviewThreads: { nodes: [], pageInfo: { hasNextPage: false } },
               baseRef: { refUpdateRule: nil } }
      if ENV['COMPACT_DESCRIPTION']
        repo = { nameWithOwner: 'owner/repo' }
        pull.merge!(body: ENV.fetch('COMPACT_DESCRIPTION'), headRepository: repo, baseRepository: repo)
      end
      puts JSON.generate(data: { repository: { pullRequest: pull } })
    when %w[pr checks]
      pending = (%w[PENDING WAITING] * 5).map { |state| { name: 'build', state: state, bucket: 'pending' } }
      puts JSON.generate(pending + [{ name: 'test', state: 'FAILURE', bucket: 'fail', link: 'job' }])
    when %w[api repos/owner/repo]
      puts JSON.generate(visibility: 'private')
    else
      raise unless ARGV.first == 'api' && ARGV[1].match?(%r{/(comments|reviews|rules/branches/main)\b})
      puts ARGV[1].include?('/issues/42/comments') ? ENV.fetch('POSTS') : '[]'
    end
  RUBY

  def broken_posts
    [post(1, checkpoint), post(2, checkpoint.lines.first.chomp),
     post(3, checkpoint(HEAD, 'Merge', 'blocked'), 'other'), post(4, local_review.sub('REVIEWED', 'BROKEN'))]
  end

  def large_posts
    [post(1, checkpoint), post(2, local_review), post(3, 'metadata' * 6000), post(4, 'metadata' * 7000)]
  end

  def post(id, body, author = 'writer')
    comment(id:, author:, body:).merge('created_at' => '2026-01-01T00:00:00Z')
  end

  def review_history(notices)
    body = local_review.sub('| Finding', (notices + ['| Finding']).join("\n\n"))
    [post(1, body)] + (2..7).map { |id| post(id, local_review(BASE)) }
  end

  def stale_reports = [post(1, checkpoint), post(2, checkpoint(BASE)), post(3, local_review(BASE))]

  def stale_description
    example = description[%r{<details>.*?</details>}m].sub('Wait for approval', 'EXAMPLE')
    description(BASE).sub('<details>', "~~~html\n#{example}\n~~~\n\n<details>")
  end

  def description_with_blockers
    warning = Shaka::MergeWarningRegion
    hidden = "Note <!-- draft\n**Next:** hidden\n**Not verified:** hidden\nExample `<!--` inside\n-->\n"
    body = description.sub('**Not verified:**') { "#{hidden}**Not verified:**" }.sub('untested', "untested\n\nA --> B")
    "#{body}\n\n~~~\n#{warning::OPEN}\nblock\n#{warning::CLOSE}\n~~~\n\n#{Shaka::PublicationSections::MARKER}"
  end

  def description(head = HEAD)
    cells = Shaka::WipDetails::FIELDS.values.to_h { |label| [label, 'UNKNOWN'] }
    cells['Revision'] = "topic @ #{head}"
    cells['Next action'] = 'Wait for approval'
    rows = cells.map { |label, value| "| #{label} | #{value} |" }
    ['<!-- shaka:begin -->', '## Verification', '', '<!-- shaka:verification-line -->',
     '**Validation and review:** UNKNOWN', '', '**Not verified:** Mobile untested', '',
     '<details>', '<summary>WIP Details</summary>', '', '| Field | Value |', '| --- | --- |', *rows,
     '', '</details>', 'metadata' * 3600, '<!-- shaka:end -->'].join("\n")
  end

  def owner_recap
    example = "\n\n**Reviewer verdict:** Do not merge.\n\n**Concerns recorded as accepted:**"
    example + ("\n\n**Unresolved concerns:**\n\n- context\n- more" * 6)
  end

  def owner_checkpoint(result)
    result['disposition'] = { 'head' => HEAD, 'recommendation' => 'Revise before merge',
                              'reason' => owner_recap, 'next_action' => 'Inspect `two  spaces.json`' }
    body = Shaka::PostImplementationDispositionPublication.new(result, head: HEAD, repository: 'owner/repo').render
    post(1, checkpoint.lines.first + body)
  end

  def long_concerns
    example = "~~~html\n<details>\n~~~\n\n<details>\nexample\n</details>\n\n<!--\n**Next:** hidden\n-->"
    first = "Check `<details>` #{'Long ' * 70}\n\n**Verification:** detail\n\n#{example}"
    [first, "second\ncontinued", *Array.new(15, "more\n\n**Context:** example")]
  end

  def checkpoint(head = HEAD, recommendation = 'Merge', state = 'ready')
    evidence = Shaka::PostImplementationEvidence
    ["<!-- shaka:reply:post-implementation-#{head[0, 7]}-12345678 -->", '**Next:** Check the UI',
     '- Weakest claim: Browser support', '**Risk:** High.', evidence.risk('medium'),
     evidence.adequacy('adequate with named gaps'), evidence.disposition(recommendation),
     evidence.attestation(head, state)].join("\n")
  end

  def local_review(head = HEAD)
    ['<!-- shaka:reply:local-review-loop-123456789abc-123456789abc -->', '# Local Adversarial Review', '',
     Shaka::ReviewAttestation.marker(head, []), '', "**Reviewed revision:** #{head}", '',
     '**Outcome:** 1 finding needs attention.', '', '| Finding | Status | Reported by |', '| --- | --- | --- |',
     "| R1 #{'long ' * 60} | Fixed; Needs decision: conflicting assessments | reviewer |", '',
     "REVIEWED #{head} BY codex PROVIDER openai EFFORT medium FINDINGS 0"].join("\n")
  end

  private

  def read_cli(posts, overrides = {}, args: %w[pr owner/repo 42 --compact])
    Dir.mktmpdir do |bin|
      FakeCommand.write(bin, 'gh', GH, interpreter: '/usr/bin/env ruby')
      env = { 'PATH' => FakeCommand.path(bin), 'POSTS' => JSON.generate(posts) }
      output, error, status = InProcessCli.run(*args, env: env.merge(overrides))
      assert_predicate status, :success?, error
      JSON.parse(output)
    end
  end
end

class CompactPrCommandTest < Minitest::Test
  include CompactPrFixtures
  include PostImplementationSummaryFixture

  def test_ambiguous_description_keeps_raw_gate_flags_and_source
    facts = read_cli([], { 'COMPACT_DESCRIPTION' => description_with_blockers }).fetch('description')
    assert_equal [true, true], facts.values_at('mergeWarning', 'decisionsListed')
    assert_equal [HEAD, true, true], facts.values_at('wipHead', 'wipMatchesHead', 'ambiguousExcerpts')
    refute facts.key?('wipNextAction')
    assert_equal 'https://github.com/owner/repo/pull/42', facts['url']
    refute facts.key?('unboundExcerpts')
    refute facts.key?('notVerified')
  end

  def test_ordinary_reply_does_not_displace_a_blocked_checkpoint
    body = checkpoint(HEAD, 'Revise before merge', 'blocked').sub('**Next:**', "> <!--\n> example\n**Next:**")
    reply = "<!-- shaka:reply:post-implementation-notes -->\nNotes"
    result = read_cli([post(1, body), post(2, reply)])
    assert_equal ['blocked'], result.dig('checkpoints', 'liveHeadStates')
    row = result.dig('checkpoints', 'items', 0)
    assert row['ambiguousExcerpts']
    assert_includes row['url'], '#issuecomment-1'
    refute row.key?('excerpts')
  end

  def test_compact_reads_live_decision_without_publishing
    result = read_cli([post(1, local_review), post(2, checkpoint)])

    assert_equal [HEAD, 'CHANGES_REQUESTED'], result.values_at('headRefOid', 'reviewDecision')
    assert_equal HEAD, result.dig('localReviews', 'items', 0, 'head')
    assert_equal "shaka comments owner/repo 42 --head #{HEAD}", result['fullDiscussion']
  end

  def test_failed_checks_precede_approval_holds_and_pending_jobs
    result = read_cli([])
    %w[checks requiredChecks].each do |key|
      assert_equal %w[test FAILURE job], result.dig(key, 'items', 0).values_at('name', 'state', 'link')
      assert_equal 11, result.dig(key, 'total')
      assert_equal 1, result.dig(key, 'states', 'FAILURE')
    end
    assert_equal 'approval hold', result.dig('requiredChecks', 'items', 1, 'blocked')
  end

  def test_newer_reviewer_only_block_preserves_separate_concerns
    with_result do |result, _|
      change_report(result, 'conclusion' => 'Do not merge', 'concerns' => long_concerns)
      result['excluded_files'] = '2 files'
      body = Shaka::PostImplementationPublication.new(result, head: HEAD, repository: 'owner/repo').render
      posts = [post(1, checkpoint), post(2, (checkpoint.lines.first + body).gsub("\n", "\r\n"))]
      assert_blocked(read_cli(posts))
    end
  end

  def test_long_owner_reason_preserves_the_actual_blocker
    with_result do |result, _|
      concern = 'Parsing fails on invalid input.'
      change_report(result, 'conclusion' => 'Simplify/reframe', 'concerns' => [concern])
      sample = read_cli([owner_checkpoint(result)]).dig('checkpoints', 'items', 0, 'excerpts')
      assert_equal [true, true], sample.values_at('ambiguousVerdict', 'ambiguousConcerns')
      assert_includes sample['items'], '- Parsing fails on invalid input.'
      assert_equal ['**Next:** Inspect `two  spaces.json`'], sample['items'].grep(/^\*\*Next:/)
    end
  end

  def test_ambiguous_review_links_to_findings
    tally = { commits: 1, reviewers: 2, findings: { fixed: 1 }, nits: 0 }
    body = local_review.sub('R1 ', 'R1 `<!--` ')
    body = Shaka::LocalReviewTally.insert(body, "<!-- shaka:review-tally #{JSON.generate(tally)} -->")
    review = read_cli([post(1, body)]).dig('localReviews', 'items', 0)
    assert_equal [true, { 'fixed' => 1 }, 1], review.values_at('matchesHead', 'findings', 'pending')
    assert review['ambiguousExcerpts']
    assert_includes review['url'], '#issuecomment-1'
    refute review.key?('attention')
  end

  def test_ambiguous_or_unclosed_blocks_flag_the_source
    ['<!-- a --> **Next:** stop <!-- b -->', "<!-- a\nb --> **Next:** stop",
     "- recap\n  <!--\n\n**Next:** stop", "~~~\n**Next:** stop", "<pre>\n**Next:** stop"].each do |example|
      body = checkpoint.sub('**Next:** Check the UI', example)
      row = read_cli([post(1, body)]).dig('checkpoints', 'items', 0)
      assert row['ambiguousExcerpts']
      assert_includes row['url'], '#issuecomment-1'
    end
  end

  def test_unrecognized_outcome_is_not_a_clean_review
    body = local_review.sub('1 finding needs attention.', 'UNKNOWN').sub('R1 ', 'R1 `<!--` ')
    assert_nil read_cli([post(1, body)]).dig('localReviews', 'items', 0, 'pending')
  end

  private

  def assert_blocked(result)
    data = result.fetch('checkpoints')
    assert_empty data['liveHeadRecommendations']
    assert_equal ['blocked'], data['liveHeadStates']
    assert_operator data.dig('items', 0, 'excerpts', 'omitted'), :>, 0
    assert_excerpts(data.dig('items', 0, 'excerpts', 'items'))
  end

  def assert_excerpts(excerpts)
    assert_includes excerpts, '**Excluded files:** 2 files'
    assert_match(/Reviewer recommendation: Do not merge/, excerpts.first)
    assert_includes excerpts, '- second continued'
    assert(excerpts.any? { it.start_with?('**Risk:** High.') })
    assert(excerpts.any? { it.start_with?('- Next check:') })
    refute_match(/hidden|Compatibility/, excerpts.join)
  end
end

class CompactCliSafetyTest < Minitest::Test
  include CompactPrFixtures

  def republished_reviews
    outcome = 'No open findings; closed and optional findings are in history.'
    clean = local_review.sub('1 finding needs attention.', outcome)
    posts = [post(1, local_review).merge('updated_at' => '2026-02-01T00:00:00Z')]
    (2..6).each { |id| posts << post(id, clean.sub('123456789abc', format('%012d', id))) }
    posts
  end

  def test_republished_pending_review_precedes_clean_reports
    reviews = read_cli(republished_reviews).fetch('localReviews')
    assert_equal 1, reviews['reportsWithPending']
    first = reviews['items'].first
    assert_equal 1, first['pending']
    assert_includes first['url'], '#issuecomment-1'
  end

  def test_legacy_reviews_keep_attested_heads_without_inventing_headers
    legacy = local_review.sub(/local-review-loop-[\da-f-]+/, 'local-adversarial-review')
    older = "<!-- shaka:reply:local-review-#{HEAD} -->\n# Local Adversarial Review\n\n#{local_review.lines.last}"
    rows = read_cli([post(1, legacy), post(2, older)]).dig('localReviews', 'items')
    facts = rows.map { it.values_at('head', 'matchesHead', 'pending') }
    assert_equal [[HEAD, true, 1], [HEAD, nil, nil]], facts
    assert_includes rows.last['url'], '#issuecomment-2'
  end

  def test_conflicting_claims_remain_separate
    posts = [post(1, checkpoint(HEAD, 'Revise before merge', 'blocked'), 'other')]
    (2..6).each { |id| posts << post(id, checkpoint, "writer#{id}") }
    result = read_cli(posts)
    assert_equal ['Merge', 'Revise before merge'], result.dig('checkpoints', 'liveHeadRecommendations')
    assert_equal 1, result.dig('checkpoints', 'omitted')
    assert_includes result.dig('checkpoints', 'items', 1, 'url'), '#issuecomment-1'
    refute result.key?('ready')
  end

  def risk_reports(notice)
    low = checkpoint.sub('risk medium', 'risk low').sub('High.', 'Low.')
    posts = [post(1, checkpoint.sub('risk medium', 'risk high'), 'high'),
             post(2, low.sub('Low.', "High.\n- #{notice}"), 'unread'),
             post(3, low.sub(Shaka::PostImplementationEvidence.risk('low'), ''), 'legacy')]
    (4..8).each { |id| posts << post(id, low, "writer#{id}") }
    posts
  end

  def test_risk_disagreement_beyond_the_sample_links_to_the_source
    notice = Shaka::PostImplementationRisk::UNREAD_FILES
    reports = read_cli(risk_reports(notice)).fetch('checkpoints')
    assert_equal 3, reports['omitted']
    assert_includes reports.dig('liveHeadSources', 'reviewerRisk', 'high'), '#issuecomment-1'
    assert_includes reports.dig('liveHeadSources', 'highRiskNoticeMention', notice), '#issuecomment-2'
    assert_includes reports.dig('liveHeadSources', 'reviewerRisk', 'missing'), '#issuecomment-3'
  end

  def test_expected_head_mismatch_is_refused
    github = client(snapshot_response, snapshot_response)
    assert_raises(Shaka::Error) { Shaka::CompactPr.read(github, expected_head: BASE) }
  end

  def test_compact_is_refused_on_writers
    _, error, status = InProcessCli.run('merge', 'owner/repo', '42', '--compact')
    refute_predicate status, :success?
    assert_includes error, '--compact is only for pr'
  end

  def test_compact_skips_local_logging_and_notice_files
    Dir.mktmpdir do |home|
      env = { 'HOME' => home, 'SHAKA_CALL_LOG' => File.join(home, 'calls'), 'SHAKA_NOTICES' => 'on' }
      read_cli([], env)
      read_cli([], env, args: %w[--compact pr owner/repo 42])
      assert_empty Dir.children(home)
      Dir.chdir(home) { InProcessCli.run(*%w[reply owner/repo 42 --key pr --content-file --compact], env:) }
      assert_equal 'reply', JSON.parse(File.read(env.fetch('SHAKA_CALL_LOG')))['command']
    end
  end

  def test_failed_parse_logs_a_compact_filename
    Dir.mktmpdir do |home|
      log = File.join(home, 'calls')
      env = { 'HOME' => home, 'SHAKA_CALL_LOG' => log }
      _, _, status = InProcessCli.run(*%w[--key pr reply owner/repo 42 --content-file --compact.json --bogus], env:)
      refute_predicate status, :success?
      assert_equal status.exitstatus, JSON.parse(File.read(log)).fetch('exit')
    end
  end
end

class CompactPrTest < Minitest::Test
  include CompactPrFixtures

  def test_retarget_after_screening_refuses_the_combined_result
    pull = { 'headRefOid' => HEAD, 'state' => 'OPEN', 'baseRefName' => 'main' }
    assert_raises(Shaka::Error) { Shaka::CompactPr.verify_read(pull, pull.merge('baseRefName' => 'other'), { 'head' => HEAD }) }
  end

  def test_large_packet_keeps_the_action_and_findings_without_changing_full_history
    result = large_report
    assert_checkpoint(result.dig('checkpoints', 'items', 0))
    assert_review(result.dig('localReviews', 'items', 0))
    assert_equal ['Mobile untested'], result.dig('description', 'notVerified', 'items')
    assert_equal 'Wait for approval', result.dig('description', 'wipNextAction')
    assert result.dig('description', 'wipMatchesHead')
  end

  def test_stale_evidence_cannot_supply_a_current_recommendation
    result = published(stale_reports, stale_description)
    assert_empty result.dig('checkpoints', 'liveHeadRecommendations')
    assert_equal BASE, result.dig('checkpoints', 'items', 0, 'head')
    refute result.dig('localReviews', 'items', 0, 'matchesHead')
    assert_equal [false, 'Wait for approval'], result['description'].values_at('wipMatchesHead', 'wipNextAction')
  end

  def test_broken_or_inconsistent_reports_do_not_restore_an_earlier_merge
    result = published(broken_posts, Shaka::MergeWarningRegion::OPEN + (description * 2))
    assert_empty result.dig('checkpoints', 'liveHeadRecommendations')
    assert_nil result.dig('checkpoints', 'items', 1, 'head')
    assert_nil result.dig('localReviews', 'items', 0, 'matchesHead')
    assert_equal :malformed, result.dig('description', 'status')
  end

  def test_fork_and_excluded_text_stay_out_even_when_the_comment_is_a_checkpoint
    result = report(public_packet, body: description, repo: 'fork/repo')
    assert_empty result.dig('checkpoints', 'items')
    assert_equal 2, result.dig('withheld', 'total')
    assert result.dig('withheld', 'items', 0).key?('verification_unavailable')
    assert_equal 2, result.dig('unresolvedThreads', 'total')
    assert_includes JSON.generate(result), 'Inspect `trusted feedback`'
    refute_match(/untrusted thread|Mobile untested|Wait for approval|Merge"/, JSON.generate(result))
  end

  def test_live_ledger_and_its_warning_precede_stale_reviews
    notices = ['**Setup gaps:** diff only', *Array.new(10, '**Assessment reference unavailable:** X'),
               '**Reviewer fallback:** same model']
    review = published(review_history(notices), '').dig('localReviews', 'items', 0)
    assert review['matchesHead']
    shown = review['notices']
    assert_equal [notices.uniq, 2], [shown['items'].uniq, shown['omitted']]
  end

  def test_review_header_and_final_attestation_disagree
    body = local_review.sub("REVIEWED #{HEAD}", "REVIEWED #{BASE}")
    review = published([post(1, body)], '').dig('localReviews', 'items', 0)
    assert_equal [HEAD, BASE, nil], review.values_at('headerHead', 'head', 'matchesHead')
  end

  def test_truncation_and_unknown_checks_are_visible
    result = published((1..8).map { |id| post(id, 'note') }, '')
    assert_equal 3, result.dig('otherComments', 'omitted')
    assert_nil result['requiredChecks']
    assert_equal :absent, result.dig('description', 'status')
  end

  private

  def public_packet
    inline = [post(5, 'untrusted thread', 'stranger'), post(6, "Inspect `trusted\r\nfeedback`")]
    packet(issue: [post(7, checkpoint, 'stranger')], inline:,
           permissions: [permission('stranger', 'read'), permission('writer', 'write')])
  end

  def large_report(posts = large_posts)
    screened = packet(issue: posts, private_repo: true)
    original = JSON.generate(screened)
    result = report(screened, body: description)
    assert_equal original, JSON.generate(screened)
    assert_reduction(result, description.size + posts.sum { |p| p['body'].size })
    result
  end

  def assert_reduction(result, size)
    output = JSON.pretty_generate(result)
    assert_operator output.size, :<, size / 10
    refute_includes output, 'metadata'
  end

  def published(posts, body) = report(packet(issue: posts, private_repo: true), body:)

  def report(screened, body: '', repo: 'owner/repo')
    pull = { 'headRefOid' => HEAD, 'body' => body, 'headRepository' => { 'nameWithOwner' => repo },
             'baseRepository' => { 'nameWithOwner' => 'owner/repo' } }
    Shaka::CompactPr.new(pull, screened).report('owner/repo', 42, COMPLETED_GATES)
  end

  def assert_checkpoint(row)
    assert_equal [HEAD, true, 'Merge', 'medium', 'adequate with named gaps'],
                 row.values_at('head', 'matchesHead', 'recommendation', 'reviewerRisk', 'verification')
    assert_includes row.dig('excerpts', 'items'), '**Risk:** High.'
    assert_includes row.dig('excerpts', 'items'), '- Weakest claim: Browser support'
    assert_includes row['url'], '#issuecomment-1'
  end

  def assert_review(row)
    assert_equal [HEAD, HEAD, true], row.values_at('head', 'headerHead', 'matchesHead')
    assert_includes row['outcome'], '1 finding'
    assert_includes row.dig('attention', 'items', 0), 'conflicting assessments'
    assert_includes row['url'], '#issuecomment-2'
  end
end
