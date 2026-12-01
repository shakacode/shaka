# frozen_string_literal: true

require_relative 'merge_review_evidence_test'
require_relative 'merge_tree_proof_test'
require 'shaka/earlier_review'

# A description without results says which published review merge would accept for the head.
class EarlierReviewTest < Minitest::Test
  include MergeReviewEvidenceFixtures

  PULL = { 'head' => { 'sha' => MergeReviewEvidenceFixtures::HEAD }, 'base' => { 'ref' => 'main' } }.freeze
  URL = 'https://example.test/c/1'

  def sentence(pull = PULL, client: @client) = Shaka::EarlierReview.sentence(client, pull)

  def test_a_review_of_the_head_is_named
    @client.comments = [attestation(HEAD)]

    assert_equal "A [local review](#{URL}) was published for `aaaaaaa`.", sentence
  end

  def test_an_earlier_review_with_only_markdown_since_still_applies
    @client.comments = [attestation(EARLIER)]
    @client.comparisons = { EARLIER => markdown_only('docs/guide.md') }

    assert_equal "The [local review](#{URL}) of `ccccccc` still covers this revision because " \
                 'only Markdown changed since the review.',
                 sentence
  end

  # MergeReviewBaseUpdateTest and MergeTreeProofTest cover the proof; this covers the wording.
  def test_a_clean_merge_of_the_base_names_the_branch_safely
    found = { 'reviewed' => EARLIER, 'comment' => 'javascript:alert(1)', 'basis' => 'unchanged_since_review' }

    assert_equal 'The local review of `ccccccc` still covers this revision because ' \
                 'the only change since then is a clean update from `main`.',
                 Shaka::EarlierReview.describe(found, 'main')
    assert_includes Shaka::EarlierReview.describe(found, 'a`b'), 'a clean update from the base.'
  end

  def test_nothing_is_said_when_code_changed_since_or_github_fails
    @client.comments = [attestation(EARLIER)]
    @client.comparisons = { EARLIER => markdown_only('lib/code.rb') }
    failing = Object.new.tap { |client| def client.viewer_login = raise(Shaka::Error, 'down') }

    assert_nil sentence
    assert_nil sentence(client: failing)
    assert_nil sentence({})
  end

  # The tree proof runs Git, so it gets the checkout only through the vetted PATH.
  def test_the_proof_gets_the_checkout_only_through_the_vetted_path
    @client.comments = [attestation(HEAD)]
    asked = nil
    vetted = lambda do |root:, select_gh:, &block|
      asked = [root, select_gh]
      block.call('/vetted/root')
    end

    assert_includes Shaka::EarlierReview.vetted_sentence(@client, PULL, root: '/checkout', safe_path: vetted),
                    'was published for `aaaaaaa`.'
    assert_equal ['/checkout', false], asked
  end

  def test_a_refused_git_still_names_a_review_without_the_proof
    @client.comments = [attestation(EARLIER)]
    @client.comparisons = { EARLIER => markdown_only('docs/guide.md') }
    refused = ->(**) { raise Shaka::Error, 'git resolves inside the candidate checkout' }

    assert_includes Shaka::EarlierReview.vetted_sentence(@client, PULL, root: '/checkout', safe_path: refused),
                    'only Markdown changed since the review.'
  end

  def test_another_accounts_attestation_is_ignored
    @client.comments = [attestation(HEAD, author: 'someone-else')]

    assert_nil sentence
  end
end

# The clean-update case reaches merge's Git proof, which needs the checkout the vetted path yields.
class EarlierReviewProofTest < Minitest::Test
  include MergeTreeProofRepository

  def lookup(safe_path)
    head = rebased_head
    client = MergeReviewEvidenceFixtures::Client.new
    fixtures = Class.new { include MergeReviewEvidenceFixtures }.new
    client.comments = [fixtures.attestation(@reviewed)]
    client.comparisons = { @reviewed => { 'status' => 'diverged', 'files' => [] },
                           ['main', head] => { 'merge_base_commit' => { 'sha' => @new_base } } }
    pull = { 'head' => { 'sha' => head }, 'base' => { 'ref' => 'main' } }
    Shaka::EarlierReview.vetted_sentence(client, pull, root: '/checkout', safe_path:)
  end

  def test_a_clean_update_is_proved_in_the_vetted_checkout
    root = @root
    vetted = ->(**, &block) { block.call(root) }

    expected = "of `#{@reviewed[0, 7]}` still covers this revision because " \
               'the only change since then is a clean update from `main`.'
    assert_includes lookup(vetted), expected
  end

  def test_a_refused_git_or_another_checkout_proves_nothing
    Dir.mktmpdir do |elsewhere|
      assert_nil lookup(->(**, &block) { block.call(elsewhere) })
    end
    assert_nil lookup(->(**) { raise Shaka::Error, 'git resolves inside the candidate checkout' })
  end
end
