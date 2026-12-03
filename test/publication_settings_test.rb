# frozen_string_literal: true

require_relative 'evidence_fixture'
require 'shaka/publication/settings'

module PublicationSettingsGitHubFixture
  private

  def prepare(root, ref, options, head: ref, published: {})
    repository = published.fetch(:repository, 'shakacode/shaka')
    pull = { 'changed_files' => 0, 'head' => { 'sha' => head, 'repo' => { 'full_name' => repository } },
             'base' => { 'sha' => ref }, 'body' => published[:body] }
    Shaka::PublicationSettings.prepare(root:, ref:, pull:,
                                       options: options.merge(root:), github: empty_diff)
  end

  def empty_diff
    Object.new.tap do |github|
      def github.repository = 'shakacode/shaka'
      def github.number = 1
      def github.api_list(_path) = []
    end
  end
end

class PublicationSettingsTest < Minitest::Test
  include EvidenceFixture
  include PublicationSettingsGitHubFixture

  def test_bound_results_render_snapshots_without_exposing_fingerprints
    with_checkout do |root, ref|
      validation = run_check(root, ref, command: 'validate')
      review = review_check(root, ref)
      with_results(validation, review) do |options|
        body = prepare(root, ref, options).detail.fetch('body')
        assert_includes body, "| Validation | Repository settings from commit [`#{ref[0, 7]}`]("
        assert_includes body, "| Review | Repository settings from commit [`#{ref[0, 7]}`]("
        refute_includes body, validation.dig('settings', 'digest')
      end
    end
  end

  def test_stale_results_refuse_publication_without_relabeling_original_evidence
    with_checkout do |root, ref|
      validation = run_check(root, ref, command: 'validate')
      review = review_check(root, ref)
      head = changed_candidate(root)
      with_results(validation, review) do |options|
        original = File.read(options.fetch(:review).first)
        assert_raises(Shaka::Error) { prepare(root, ref, options.except(:validation), head:) }
        assert_equal original, File.read(options.fetch(:review).first)
      end
    end
  end

  def test_settings_mismatch_requires_rerun
    with_checkout do |root, ref|
      validation = run_check(root, ref, command: 'validate')
      with_results(validation, review_check(root, ref)) do |options|
        assert_raises(Shaka::Error) { prepare(root, ref, options.except(:validation)) }
        File.write(File.join(root, '.agents/shaka/bin/validate'), "#!/bin/sh\nexit 0\n# changed\n")
        assert_raises(Shaka::Error) { prepare(root, ref, options) }
      end
    end
  end

  def test_older_results_do_not_gain_a_retroactive_settings_snapshot
    with_checkout do |root, ref|
      validation = run_check(root, ref, command: 'validate').except('public_settings', 'machine')
      review = review_check(root, ref).except('public_settings')
      with_results(validation, review) do |options|
        body = prepare(root, ref, options).detail.fetch('body')
        assert_match(/\| Validation \| UNKNOWN \| UNKNOWN: \d+s \|/, body)
        assert_includes body, "Current settings: Repository settings from commit [`#{ref[0, 7]}`]("
      end
    end
  end

  def test_editing_only_public_settings_cannot_publish_false_values
    with_checkout do |root, ref|
      validation = run_check(root, ref, command: 'validate')
      validation.fetch('public_settings')['merge.preference'] = 'ask'
      with_results(validation, review_check(root, ref)) do |options|
        assert_raises(Shaka::Error) { prepare(root, ref, options) }
      end
    end
  end

  def test_unknown_settings_are_visible_on_unfinished_descriptions
    body = Shaka::PublicationSettings.new.detail.fetch('body')
    assert_includes body, 'No matching check records supplied'
    assert_includes body, 'Current settings: UNKNOWN'
  end

  def test_unfinished_team_description_preserves_its_location_choice
    with_checkout do |root, ref|
      settings = prepare(root, ref, {})
      assert_predicate settings, :include_checkout_path?
      assert_includes settings.detail.fetch('body'),
                      "Current settings: Repository settings from commit [`#{ref[0, 7]}`]("
    end
  end

  private

  def changed_candidate(root)
    File.write(File.join(root, 'feature'), 'changed')
    git(root, 'add', 'feature')
    commit(root)
    git(root, 'rev-parse', 'HEAD')
  end

  def with_results(validation, review)
    Tempfile.create(['validation-', '.json']) do |first|
      Tempfile.create(['review-', '.json']) do |second|
        first.write(JSON.generate(validation))
        second.write(JSON.generate(review))
        first.flush
        second.flush
        yield validation: [first.path], review: [second.path]
      end
    end
  end
end

class PublicationValidationPreservationTest < Minitest::Test
  include EvidenceFixture
  include PublicationSettingsGitHubFixture

  def test_review_only_republish_cannot_erase_validation_already_published_for_this_head
    with_review do |root, ref, paths|
      body = published_body("`validate_local` passed; local review by openai/codex at `#{ref[0, 7]}`.")
      error = assert_raises(Shaka::Error) { prepare(root, ref, paths, published: { body: }) }

      assert_includes error.message, 'Include --validation-result'
    end
  end

  def test_review_only_publication_on_a_fork_uses_the_separate_review_path
    with_review do |root, ref, paths|
      published = { repository: 'contributor/shaka' }
      error = assert_raises(Shaka::Error) { prepare(root, ref, paths, published:) }

      assert_includes error.message, 'Publish the review separately'
    end
  end

  def test_review_only_publication_names_the_missing_validation_and_reviewed_head
    with_review do |root, ref, paths|
      body = published_body('`validate` passed; local review by openai/codex at `aaaaaaa`.')
      settings = prepare(root, ref, paths, published: { body: })
      line = Shaka::VerificationLine.render(settings.verdict)

      assert_includes line, 'Local validation result unavailable for this commit.'
      assert_includes line, "local review by openai/codex at `#{ref[0, 7]}`."
    end
  end

  private

  def with_review
    with_checkout do |root, ref|
      Tempfile.create(['review-ledger-', '.json']) do |ledger|
        with_results(validation: nil, review: ledger_review(root, ref, ledger)) do |paths|
          yield root, ref, paths.except(:validation)
        end
      end
    end
  end

  def ledger_review(root, ref, ledger)
    review = review_check(root, ref)
    round = review.slice('head', 'reviewer').merge('findings' => [])
    ledger.write(JSON.generate('id' => 'original', 'rounds' => [round]))
    ledger.flush
    review.merge('status' => 'completed', 'ledger' => ledger.path, 'ledger_id' => 'original', 'round' => 1)
  end

  def published_body(line)
    "<!-- shaka:begin -->\n#{Shaka::VerificationLine::MARKER}\n#{Shaka::VerificationLine::LABEL} #{line}\n" \
      '<!-- shaka:end -->'
  end
end

# The Human comments list reads its ignored patterns from the trusted settings, not the public snapshot.
class PublicationIgnoredCommentsSettingTest < Minitest::Test
  include EvidenceFixture

  def test_the_repository_s_ignored_comment_patterns_reach_the_description
    with_checkout('pr_description' => { 'ignored_human_comments' => ['+deploy'] }) do |root, ref|
      pull = { 'changed_files' => 0, 'head' => { 'sha' => ref }, 'base' => { 'sha' => ref } }
      github = Object.new.tap do |client|
        def client.repository = 'shakacode/shaka'
        def client.number = 1
        def client.api_list(_path) = []
      end
      settings = Shaka::PublicationSettings.prepare(root:, ref:, pull:, options: { root: }, github:)

      assert_equal ['+deploy'], settings.ignored_human_comments
    end
  end
end
