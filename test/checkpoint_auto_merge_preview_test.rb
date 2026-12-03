# frozen_string_literal: true

require_relative 'post_implementation_publication_test'
require_relative 'repository_fixture'

# Answers the size and changed-file reads the preview makes beside the checkpoint's own.
class PreviewGitHub < PostImplementationPublicationFixture::GitHub
  attr_accessor :files, :changed_files, :labels

  def snapshot
    names = labels || []
    super.merge('changedFiles' => files.length, 'additions' => 40, 'deletions' => 10,
                'labels' => { 'totalCount' => names.length, 'nodes' => names.map { |name| { 'name' => name } } })
  end

  def api(path, **)
    pull = super
    path.end_with?('/pulls/1') ? pull.merge('changed_files' => changed_files || files.length) : pull
  end

  def api_list(path)
    return files.map { |name| { 'filename' => name } } if path.include?('/pulls/1/files')

    super
  end
end

# Publishes a checkpoint under the given merge settings and changed files, and returns its body.
module AutoMergePreviewFixture
  include PostImplementationPublicationFixture
  include RepositoryConfigTestHelpers

  # report takes the verdict: or rating: to publish; client sets PreviewGitHub's changed_files or labels.
  def body_for(files, merge: { 'preference' => 'ask' }, settings: {}, report: {}, **client)
    with_repository(settings.merge('merge' => merge)) do |root|
      trust!(root)
      with_result do |result, path|
        revise(result, **report)
        github = preview_github(files, client)
        publish_at(root, result, path, github)
        return github.bodies.first.first
      end
    end
  end

  def preview_github(files, client)
    github = PreviewGitHub.new('a' * 40).tap { |preview| preview.files = files }
    client.each { |key, value| github.public_send("#{key}=", value) }
    github
  end

  def revise(result, verdict: nil, rating: nil)
    report = JSON.parse(File.read(result['report']))
    report['verification_adequacy'] = ADEQUACY.merge('verdict' => verdict) if verdict
    report['risk'] = RISK.merge('rating' => rating) if rating
    File.write(result['report'], JSON.generate(report))
  end

  def trust!(root)
    system('git', '-C', root, 'init', '--quiet', exception: true)
    system('git', '-C', root, 'add', '.', exception: true)
    system('git', '-C', root, '-c', 'user.name=Test', '-c', 'user.email=test@example.com',
           'commit', '--quiet', '-m', 'trusted', exception: true)
  end

  def publish_at(root, result, path, github)
    File.write(path, JSON.generate(result))
    arguments = ['publish', 'example/test', '1', '--content-file', path, '--squash-message', message_file(path),
                 '--root', root, '--ref', 'HEAD']
    capture_io { assert_equal 0, Shaka::PostImplementation.run(arguments, github:) }
  end
end

# A ready checkpoint on Ask says whether merge.auto_merge_max_risk, low by default, would have let Auto merge the PR.
class CheckpointAutoMergePreviewTest < Minitest::Test
  include AutoMergePreviewFixture

  MIGRATION = 'db/migrate/1_add_index.rb'

  def test_a_verdict_that_stops_auto_hands_the_pr_back
    assert_includes body_for(%w[lib/fix.rb], report: { verdict: 'cannot judge' }),
                    "would hand this PR back: the checkpoint's verdict on its verification is cannot judge."
    refute_includes body_for(%w[lib/fix.rb], report: { verdict: 'adequate with named gaps' }), 'hand this PR back'
  end

  # With no merge.auto_merge_max_risk in the settings, the default low applies.
  def test_says_a_low_rated_pr_passes_without_promising_a_merge
    body = body_for(%w[lib/fix.rb test/fix_test.rb README.md])
    risk = body[%r{<details>\n<summary>Risk details</summary>.*?</details>}m]
    assert_includes risk, '**Auto merge preview:** this PR passes the risk rating and size checks Auto applies; ' \
                          'the agent would still judge its risk and compatibility before merging.'
    assert_includes risk, '_With `merge.auto_merge_max_risk: low`, an agent merges a low rating; a person merges ' \
                          'the rest._'
    refute_includes body.sub(risk, ''), '**Auto merge preview:**'
  end

  # The fixture's reviewer rates low; the changed files can raise it.
  def test_the_risk_rating_comes_from_the_reviewer_and_high_risk_areas
    assert_includes body_for(%w[lib/fix.rb]), "**Risk:** Low.\n"
    migration = body_for(['lib/fix.rb', MIGRATION])
    assert_includes migration, "**Risk:** High, raised from the reviewer's low by `database` (`#{MIGRATION}`)."
    refute_includes migration, 'The risk rating above'
    assert_includes body_for([MIGRATION], settings: { 'high_risk_areas' => { 'database' => [] } }), '**Risk:** Low.'
  end

  def test_names_the_file_that_would_hand_the_pr_back
    assert_includes body_for(['lib/fix.rb', MIGRATION]),
                    "would hand this PR back: `#{MIGRATION}` is in high-risk area `database`."
    assert_includes body_for(%w[lib/fix.rb], report: { rating: 'medium' }),
                    'would hand this PR back: the checkpoint rates this head medium risk.'
  end

  def test_names_a_hold_label_whatever_the_files
    assert_includes body_for(%w[lib/fix.rb], labels: %w[bug Hold]),
                    'would hand this PR back: it carries the hold label `Hold`.'
    label = 'hold `` until review'
    assert_includes body_for(%w[lib/fix.rb], labels: [label],
                                             merge: { 'preference' => 'ask', 'hold_labels' => [label] }),
                    "it carries the hold label ``` #{label} ```"
    assert_includes body_for(%w[README.md], labels: ['hold']),
                    'would hand this PR back: it carries the hold label `hold`.'
  end

  def test_counts_merge_limits
    files = (1..30).map { |n| "lib/f#{n}.rb" }

    assert_includes body_for(files), 'would hand this PR back: it is past `merge.limits` (changed_files 30 > 29).'
  end

  def test_names_both_limits_and_the_held_file
    files = [*(1..29).map { |n| "lib/f#{n}.rb" }, MIGRATION]

    assert_includes body_for(files), "(changed_files 30 > 29); `#{MIGRATION}` is in high-risk area `database`"
  end

  def test_an_unreadable_file_list_is_named_plainly
    assert_includes body_for(%w[lib/fix.rb], changed_files: 2),
                    "would hand this PR back: Shaka could not read this PR's changed files."
  end

  def test_no_preview_under_auto
    refute_includes body_for(%w[lib/fix.rb], merge: { 'preference' => 'auto' }), 'Auto merge preview'
  end

  def test_unreadable_settings_leave_the_preview_out_and_still_publish
    with_result do |result, path|
      github = PreviewGitHub.new('a' * 40)
      github.files = %w[lib/fix.rb]
      Dir.mktmpdir { |empty| publish_at(empty, result, path, github) }

      refute_includes github.bodies.first.first, 'Auto merge preview'
    end
  end
end
