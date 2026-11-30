# frozen_string_literal: true

require_relative 'github_helper'

# Fixtures shared by the description and reply surfaces.
module PublicationFixtures
  include GitHubHelper

  BODY = "🤖 Codex · OpenAI · terra · low\n\nA summary.\n"
  MANAGED = "<!-- shaka:begin -->\n#{BODY}<!-- shaka:end -->".freeze
  # What the prose limits measure before a description is merged.
  RENDERED = ['<p>A summary.</p>', 'private stderr must not be disclosed', GitHubHelper::STATUS.new(0)].freeze

  def pull_response(body)
    response({ 'id' => 1, 'number' => 42, 'body' => body })
  end

  def html_response(html)
    [html, 'private stderr must not be disclosed', STATUS.new(0)]
  end

  def sent_body(index = 4) = JSON.parse(@calls[index].last)['body']

  def viewer_response(login = 'shaka-bot') = response({ 'login' => login })

  def full_page = Array.new(100) { |index| keyed(index + 100, 'filler') }

  def keyed(id, body, login = 'shaka-bot')
    { 'id' => id, 'body' => body, 'user' => { 'login' => login } }
  end

  def sent_method(index = 2)
    argv = @calls[index].first
    argv[argv.index('--method') + 1]
  end

  def call_text(index) = @calls[index].first.join(' ')

  def thread_comment(id:, author:, body:, reply_to: nil)
    { 'id' => id, 'body' => body, 'in_reply_to_id' => reply_to,
      'user' => { 'login' => author, 'type' => 'User' },
      'html_url' => "https://github.com/owner/repo/pull/42#discussion_r#{id}" }
  end

  def trusted_authors(*logins)
    { users: logins, bots: [], metadata_bots: [], teams: [] }
  end

  def public_reply_client(comments, posted)
    client(pull_response(''), viewer_response, response(comments), response({ 'visibility' => 'public' }),
           html_response('<p>ok</p>'), response({ 'id' => 9, 'body' => posted }))
  end
end

class GitHubTaskQaDescriptionTest < Minitest::Test
  include PublicationFixtures

  def test_first_draft_description_records_qa
    flagged = "<!-- shaka:qa-required -->\n#{MANAGED}"
    github = client(draft_pull(''), RENDERED, html_response('<p>ok</p>'), draft_pull(''), draft_pull(flagged))

    github.description(body: BODY, supplied: -> { { 'qa_required' => true } })

    assert_equal flagged, sent_body
    assert Shaka::TaskQa.recorded?(sent_body)
  end

  def test_republishing_a_draft_keeps_the_record_without_repeating_the_flag
    existing = "<!-- shaka:qa-required -->\n#{MANAGED}"
    updated = existing.sub('A summary.', 'Updated summary.')
    github = client(draft_pull(existing), RENDERED, html_response('<p>ok</p>'),
                    draft_pull(existing), draft_pull(updated))

    github.description(body: BODY.sub('A summary.', 'Updated summary.'))

    assert_equal updated, sent_body
    assert Shaka::TaskQa.recorded?(sent_body)
  end

  private

  def draft_pull(body) = response({ 'id' => 1, 'number' => 42, 'body' => body, 'draft' => true })
end

# A description must merge into the existing body and be confirmed once stored.
class GitHubDescriptionTest < Minitest::Test
  include PublicationFixtures

  def test_description_keeps_content_other_authors_appended
    existing = "old\n\n<!-- coderabbit -->\nSummary by CodeRabbit"
    github = client(pull_response(existing), RENDERED, html_response('<p>ok</p>'), pull_response(existing),
                    pull_response("#{MANAGED}\n\n#{existing}"))
    github.description(body: BODY)
    sent = sent_body
    assert_equal "#{MANAGED}\n\n#{existing}", sent
    assert_includes sent, 'Summary by CodeRabbit'
  end

  # Break: reading the body separately for carried usage reopens the window check_unchanged narrows.
  def test_description_builds_the_body_from_the_same_read_it_guards
    existing = "#{MANAGED}\n\nSummary by CodeRabbit"
    updated = "<!-- shaka:begin -->\nBuilt from #{existing.size}.\n<!-- shaka:end -->\n\nSummary by CodeRabbit"
    github = client(pull_response(existing), RENDERED, html_response('<p>ok</p>'), pull_response(existing),
                    pull_response(updated))
    github.description { |read| "Built from #{read['body'].size}.\n" }
    assert_equal updated, sent_body
  end

  def test_description_refuses_a_head_change_while_rendering
    first = { 'body' => '', 'head' => { 'sha' => 'a' * 40 } }
    second = first.merge('head' => { 'sha' => 'b' * 40 })
    github = client(response(first), RENDERED, html_response('<p>ok</p>'), response(second))
    error = assert_raises(Shaka::Error) { github.description(body: BODY) }
    assert_includes error.message, 'PR revision changed'
    assert_equal 4, @calls.size
  end

  # Break: carried usage records grow the body until GitHub rejects it with an opaque error.
  def test_description_over_the_github_body_limit_is_refused_before_writing
    github = client(pull_response(''))
    error = assert_raises(Shaka::Error) { github.description(body: "#{'x' * 65_536}\n") }
    assert_match(/65536/, error.message)
    assert_equal 1, @calls.size
  end

  def test_republishing_replaces_only_the_managed_region
    existing = "#{MANAGED}\n\nSummary by CodeRabbit"
    updated = "<!-- shaka:begin -->\nNew text.\n<!-- shaka:end -->\n\nSummary by CodeRabbit"
    github = client(pull_response(existing), RENDERED, html_response('<p>ok</p>'), pull_response(existing),
                    pull_response(updated))
    github.description(body: "New text.\n")
    assert_equal updated, sent_body
    assert_equal 1, sent_body.scan('<!-- shaka:begin -->').size
  end

  def test_an_ambiguous_managed_region_is_refused_rather_than_truncating_the_body
    quoted = "Docs quoting <!-- shaka:begin --> in prose.\n\n#{MANAGED}\n\nkeep me"
    github = client(pull_response(quoted), RENDERED)
    error = assert_raises(Shaka::Error) { github.description(body: BODY) }
    assert_includes error.message, 'ambiguous'
    assert_equal 1, @calls.size
  end

  def test_an_edit_that_lands_while_the_update_is_prepared_is_not_erased
    github = client(pull_response('original'), RENDERED, html_response('<p>ok</p>'), pull_response('someone edited'))
    error = assert_raises(Shaka::Error) { github.description(body: BODY) }
    assert_includes error.message, 'changed while'
    assert_equal 4, @calls.size, 'the update must not be written after a concurrent edit'
  end

  def test_stored_body_that_does_not_match_the_submission_is_reported
    github = client(pull_response(''), RENDERED, html_response('<p>ok</p>'), pull_response(''),
                    pull_response('something else'))
    assert_raises(Shaka::Error) { github.description(body: BODY) }
  end

  def test_a_description_quoting_a_nul_escape_confirms_after_github_rewrites_it
    body = "#{BODY}A path like `/bad\\u0000path` fails.\n"
    stored = "<!-- shaka:begin -->\n#{BODY}A path like `/bad\\^@path` fails.\n<!-- shaka:end -->"
    github = client(pull_response(''), RENDERED, html_response('<p>ok</p>'), pull_response(''), pull_response(stored))
    assert_equal stored, github.description(body:)['body']
  end

  def test_a_table_that_github_does_not_render_is_reported
    table = "#{BODY}\n| A | B |\n| --- | --- |\n| 1 | 2 |\n"
    github = client(pull_response(''), RENDERED, html_response('<p>| A | B |</p>'))
    error = assert_raises(Shaka::Error) { github.description(body: table) }
    assert_includes error.message, 'table'
  end

  def test_a_rendered_table_passes_the_readback
    table = "#{BODY}\n| A | B |\n| --- | --- |\n| 1 | 2 |\n"
    managed = "<!-- shaka:begin -->\n#{table}<!-- shaka:end -->"
    github = client(pull_response(''), RENDERED, html_response('<table><tr><td>1</td></tr></table>'), pull_response(''),
                    pull_response(managed))
    assert_equal managed, github.description(body: table)['body']
  end

  def test_escape_sequences_surviving_into_the_rendered_output_are_reported
    github = client(pull_response(''), RENDERED, html_response('<p>A summary.\n\nMore.</p>'))
    error = assert_raises(Shaka::Error) { github.description(body: BODY) }
    assert_includes error.message, 'escape sequence'
  end
end

# A reply must find its own keyed comment and never touch anyone else's.
class GitHubReplyTest < Minitest::Test
  include PublicationFixtures

  def test_an_inline_reply_is_created_on_the_original_review_thread
    posted = "<!-- shaka:reply:fix-1 -->\n#{BODY}"
    root = thread_comment(id: 4_031_740_163, author: 'reviewer', body: 'finding')
    github = public_reply_client([root], posted)
    github.reply(body: BODY, key: 'fix-1', comment: 4_031_740_163, trust_config: trusted_authors('reviewer'))
    assert_equal ['POST', true, true, posted],
                 [sent_method(5), call_text(2).include?('pulls/42/comments?per_page=100'),
                  call_text(5).include?('pulls/42/comments/4031740163/replies'), sent_body(5)]
  end

  def test_an_inline_reply_reuses_its_key_only_within_the_same_thread
    posted = "<!-- shaka:reply:fix-1 -->\n#{BODY}"
    comments = [thread_comment(id: 8, author: 'shaka-bot', body: "<!-- shaka:reply:fix-1 -->\nother", reply_to: 99),
                thread_comment(id: 7, author: 'shaka-bot', body: "<!-- shaka:reply:fix-1 -->\nold",
                               reply_to: 4_031_740_163),
                thread_comment(id: 4_031_740_163, author: 'reviewer', body: 'finding')]
    github = public_reply_client(comments, posted)
    github.reply(body: BODY, key: 'fix-1', comment: 4_031_740_163,
                 trust_config: trusted_authors('reviewer'))
    assert_equal ['PATCH', true], [sent_method(5), call_text(5).include?('pulls/comments/7')]
  end

  def test_an_invalid_inline_comment_id_never_contacts_github
    assert_raises(Shaka::Error) { client.reply(body: BODY, key: 'fix-1', comment: 0) }
    assert_empty @calls
  end

  def test_replies_reuse_their_keyed_comment_instead_of_duplicating_it
    listed = response([keyed(7, "<!-- shaka:reply:fix-1 -->\nold")])
    github = client(pull_response(''), viewer_response, listed, html_response('<p>ok</p>'),
                    response({ 'id' => 7, 'body' => "<!-- shaka:reply:fix-1 -->\n#{BODY}" }))
    github.reply(body: BODY, key: 'fix-1')
    assert_equal 'PATCH', sent_method(4)
    assert_includes @calls[4].first.join(' '), 'issues/comments/7'
  end

  def test_a_reply_without_an_existing_comment_is_created_once
    github = client(pull_response(''), viewer_response, response([]), html_response('<p>ok</p>'),
                    response({ 'id' => 9, 'body' => "<!-- shaka:reply:fix-1 -->\n#{BODY}" }))
    github.reply(body: BODY, key: 'fix-1')
    assert_equal 'POST', sent_method(4)
  end

  # GitHub stores the six characters backslash-u-0000 as backslash-caret-at (seen on PR #1115).
  def test_a_quoted_nul_escape_that_github_rewrites_still_confirms
    body = "#{BODY}A path like `/bad\\u0000path` fails.\n"
    stored = "<!-- shaka:reply:fix-1 -->\n#{BODY}A path like `/bad\\^@path` fails.\n"
    github = client(pull_response(''), viewer_response, response([]), html_response('<p>ok</p>'),
                    response({ 'id' => 9, 'body' => stored }))
    assert_equal stored, github.reply(body:, key: 'fix-1')['body']
  end

  def test_a_stored_difference_beyond_the_nul_rewrite_is_still_reported
    body = "#{BODY}A path like `/bad\\u0000path` fails.\n"
    stored = "<!-- shaka:reply:fix-1 -->\n#{BODY}A path like `/bad\\^@path` failed.\n"
    github = client(pull_response(''), viewer_response, response([]), html_response('<p>ok</p>'),
                    response({ 'id' => 9, 'body' => stored }))
    error = assert_raises(Shaka::Error) { github.reply(body:, key: 'fix-1') }
    assert_includes error.message, 'does not match what was submitted'
  end

  def test_an_invalid_reply_key_never_contacts_github
    ['', 'has space', 'a' * 65, nil].each do |key|
      assert_raises(Shaka::Error) { client.reply(body: BODY, key: key) }
      assert_empty @calls
    end
  end

  def test_a_comment_written_by_someone_else_is_never_overwritten
    listed = response([keyed(7, "<!-- shaka:reply:fix-1 -->\ntheirs", 'a-contributor')])
    github = client(pull_response(''), viewer_response, listed, html_response('<p>ok</p>'),
                    response({ 'id' => 9, 'body' => "<!-- shaka:reply:fix-1 -->\n#{BODY}" }))
    github.reply(body: BODY, key: 'fix-1')
    assert_equal 'POST', sent_method(4)
  end

  def test_a_marker_quoted_inside_a_comment_is_never_overwritten
    listed = response([keyed(7, 'quoting <!-- shaka:reply:fix-1 --> in passing')])
    github = client(pull_response(''), viewer_response, listed, html_response('<p>ok</p>'),
                    response({ 'id' => 9, 'body' => "<!-- shaka:reply:fix-1 -->\n#{BODY}" }))
    github.reply(body: BODY, key: 'fix-1')
    assert_equal 'POST', sent_method(4)
  end

  def test_a_separator_row_inside_a_code_fence_is_not_expected_to_render
    documented = "#{BODY}\n```\n| A | B |\n| --- | --- |\n```\n"
    managed = "<!-- shaka:begin -->\n#{documented}<!-- shaka:end -->"
    github = client(pull_response(''), RENDERED, html_response('<pre>| --- | --- |</pre>'), pull_response(''),
                    pull_response(managed))
    assert_equal managed, github.description(body: documented)['body']
  end

  def test_escape_sequences_inside_rendered_code_are_allowed
    github = client(pull_response(''), RENDERED, html_response('<p>Use <code>\\n</code> here.</p>'), pull_response(''),
                    pull_response(MANAGED))
    assert_equal MANAGED, github.description(body: BODY)['body']
  end

  def test_a_number_that_is_not_a_pull_request_is_refused_before_any_comment_is_touched
    github = client(response({}, status: 1))
    assert_raises(Shaka::Error) { github.reply(body: BODY, key: 'fix-1') }
    assert_equal 1, @calls.size
  end
end

# Reviewer reports are quoted verbatim, so only the text around them gets the escape check.
class GitHubVerbatimReplyTest < Minitest::Test
  include PublicationFixtures

  # https://github.com/shakacode/shaka/issues/646: a reviewer report's backtick closed its code span
  # early, so GitHub showed a literal `\n` outside code and the whole review comment was refused.
  def test_a_verbatim_report_may_render_an_escape_outside_code
    report = 'The fixture is `"`\\n"`.'
    posted = "<!-- shaka:reply:review -->\n#{BODY}\n#{report}\n"
    github = client(pull_response(''), viewer_response, response([]), html_response('<p><code>"</code>\\n"`.</p>'),
                    html_response('<p>ok</p>'), response({ 'id' => 9, 'body' => posted }))
    github.reply(body: "#{BODY}\n#{report}\n", key: 'review', verbatim: [report])
    checked = JSON.parse(@calls[4].last)['text']
    assert_equal ['POST', false, true], [sent_method(5), checked.include?(report), checked.include?('A summary.')]
  end

  def test_text_around_a_verbatim_report_keeps_the_escape_check
    report = 'The fixture is `"`\\n"`.'
    github = client(pull_response(''), viewer_response, response([]), html_response('<p>ok</p>'),
                    html_response('<p>Shaka \\n text</p>'))
    error = assert_raises(Shaka::Error) do
      github.reply(body: "#{BODY}\nShaka \\n text\n\n#{report}\n", key: 'review', verbatim: [report])
    end
    assert_includes error.message, 'escape sequence'
    assert_equal 5, @calls.size
  end

  def test_an_empty_or_repeated_verbatim_text_cannot_hide_surrounding_text
    github = client(pull_response(''), viewer_response, response([]), html_response('<p>ok</p>'),
                    html_response('<p>Shaka \\n quoted</p>'))
    assert_raises(Shaka::Error) do
      github.reply(body: "#{BODY}\nquoted\n\nShaka \\n quoted\n", key: 'review', verbatim: ['', 'quoted'])
    end
    checked = JSON.parse(@calls[4].last)['text']
    assert_equal [false, true], [checked.include?("\nquoted\n"), checked.include?('Shaka \\n quoted')]
  end
end

# The reply listing must page with flags gh actually accepts.
class GitHubReplyPaginationTest < Minitest::Test
  include PublicationFixtures

  def test_the_reply_listing_uses_flags_gh_accepts
    github = client(pull_response(''), viewer_response, response([]), html_response('<p>ok</p>'),
                    response({ 'id' => 9, 'body' => "<!-- shaka:reply:fix-1 -->\n#{BODY}" }))
    github.reply(body: BODY, key: 'fix-1')
    listing = call_text(2)
    refute_includes listing, '--slurp'
    refute_includes listing, '--paginate'
    assert_includes listing, 'per_page=100'
    assert_includes listing, 'page=1'
  end

  def test_replies_are_fetched_across_every_page
    existing = keyed(7, "<!-- shaka:reply:fix-1 -->\nold")
    github = client(pull_response(''), viewer_response, response(full_page), response([existing]),
                    html_response('<p>ok</p>'),
                    response({ 'id' => 7, 'body' => "<!-- shaka:reply:fix-1 -->\n#{BODY}" }))
    github.reply(body: BODY, key: 'fix-1')
    assert_includes call_text(3), 'page=2'
    assert_equal ['PATCH', true], [sent_method(5), call_text(5).include?('issues/comments/7')]
  end

  def test_a_short_page_ends_the_reply_listing
    github = client(pull_response(''), viewer_response, response([keyed(6, 'first page')]),
                    html_response('<p>ok</p>'),
                    response({ 'id' => 9, 'body' => "<!-- shaka:reply:fix-1 -->\n#{BODY}" }))
    github.reply(body: BODY, key: 'fix-1')
    assert_equal 5, @calls.size
  end

  def test_a_comment_listing_that_is_not_an_array_is_reported
    github = client(pull_response(''), viewer_response, response({ 'message' => 'Not Found' }))
    assert_raises(Shaka::Error) { github.reply(body: BODY, key: 'fix-1') }
  end
end

# A target with more comment pages than Shaka reads must be refused, not truncated.
class GitHubReplyLimitTest < Minitest::Test
  include PublicationFixtures

  def test_a_target_with_more_pages_than_shaka_reads_is_refused
    pages = Array.new(21) { response(full_page) }
    github = client(pull_response(''), viewer_response, *pages)
    error = assert_raises(Shaka::Error) { github.reply(body: BODY, key: 'fix-1') }
    assert_includes error.message, 'pages'
  end
end
