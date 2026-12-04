# frozen_string_literal: true

require_relative 'github_helper'

# A GitHub App installation token, such as a Cursor cloud agent's, gets 403 from GET /user.
# Shaka still has to know which comments are its own, so it names the token's bot account
# instead of failing every publishing command.
class PublisherLoginTest < Minitest::Test
  include GitHubHelper

  THREAD = 'PRRT_kwDOExample'
  INTEGRATION = 'gh: Resource not accessible by integration (HTTP 403)'

  def test_a_personal_token_publishes_as_its_user
    github = client(response({ 'login' => 'justin808' }))

    assert_equal 'justin808', github.viewer_login
    assert_equal 1, @calls.size
  end

  # GITHUB_TOKEN answered GraphQL viewer with github-actions[bot] in a probe run on 2026-12-03.
  def test_an_installation_token_publishes_as_its_bot_account
    github = client(refused_user, installation, viewer('cursor[bot]'))

    assert_equal 'cursor[bot]', github.viewer_login
    assert_equal(%w[user installation/repositories?per_page=1 graphql], @calls.map { |argv, _| argv[2] })
  end

  def test_the_login_is_read_once_per_client
    github = client(refused_user, installation, viewer('cursor[bot]'))

    2.times { github.viewer_login }
    assert_equal 3, @calls.size
  end

  # A 403 from a token that is not an installation token keeps its own failure.
  def test_a_refused_user_read_without_an_installation_keeps_the_refusal
    github = client(refused_user, failed(403, 'gh: You must authenticate with an installation access token (HTTP 403)'))

    error = assert_raises(Shaka::Error) { github.viewer_login }
    assert_equal 403, error.http_status
    assert_includes error.message, 'gh api user failed'
  end

  # Only a refusal can mean an installation token; a bad credential or an outage never becomes a bot identity.
  def test_other_user_read_failures_do_not_look_for_an_installation
    [401, 500].each do |status|
      github = client(failed(status, "gh: failure (HTTP #{status})"))

      error = assert_raises(Shaka::Error) { github.viewer_login }
      assert_equal status, error.http_status
      assert_equal 1, @calls.size
    end
  end

  # An installation token always publishes as an app's bot account, so any other name is refused.
  def test_an_installation_viewer_that_is_not_a_bot_is_refused
    github = client(refused_user, installation, viewer('justin808'))

    error = assert_raises(Shaka::Error) { github.viewer_login }
    assert_includes error.message, 'installation token'
  end

  def test_an_installation_viewer_without_a_login_is_refused
    github = client(refused_user, installation, response({ 'data' => { 'viewer' => {} } }))

    assert_raises(Shaka::Error) { github.viewer_login }
  end

  # GraphQL names a bot comment author without the [bot] suffix that viewer and REST report.
  def test_a_graphql_bot_author_reads_as_its_account
    assert_equal 'cursor[bot]', Shaka::GitHub::PublisherLogin.author({ 'login' => 'cursor', '__typename' => 'Bot' })
    assert_equal 'justin808', Shaka::GitHub::PublisherLogin.author({ 'login' => 'justin808', '__typename' => 'User' })
    assert_nil Shaka::GitHub::PublisherLogin.author(nil)
  end

  # Resolving a review thread needs this account's reply, which GraphQL lists under the bot's short name.
  def test_a_review_thread_reply_from_this_bot_counts_as_its_own
    github = client(refused_user, installation, viewer('cursor[bot]'), thread_with_bot_reply, resolved_thread)

    assert_equal({ 'thread_id' => THREAD, 'is_resolved' => true }, github.resolve_thread(THREAD))
    assert_includes JSON.parse(@calls[3].last)['query'], '__typename'
  end

  private

  def refused_user = failed(403, INTEGRATION)
  def installation = response({ 'total_count' => 1, 'repositories' => [{ 'full_name' => 'owner/repo' }] })
  def viewer(login) = response({ 'data' => { 'viewer' => { 'login' => login } } })

  def thread_with_bot_reply
    reply = { 'author' => { 'login' => 'cursor', '__typename' => 'Bot' }, 'body' => "<!-- shaka:reply:fix -->\nFixed." }
    comments = { 'nodes' => [{ 'author' => { 'login' => 'reviewer' }, 'body' => 'Fix' }, reply],
                 'pageInfo' => { 'hasNextPage' => false } }
    threads = { 'nodes' => [{ 'id' => THREAD, 'isResolved' => false, 'comments' => comments }],
                'pageInfo' => { 'hasNextPage' => false } }
    response({ 'data' => { 'repository' => { 'pullRequest' => { 'reviewThreads' => threads } } } })
  end

  def resolved_thread
    response({ 'data' => { 'resolveReviewThread' => { 'thread' => { 'id' => THREAD, 'isResolved' => true } } } })
  end

  def failed(_status, stderr) = ['{"message":"refused"}', stderr, STATUS.new(1)]
end
