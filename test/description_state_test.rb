# frozen_string_literal: true

require_relative 'finish_check_fixture'
require_relative 'finish_test'
require_relative 'github_publication_test'
require_relative 'description_usage_archive_test'

class DescriptionStateTest < Minitest::Test
  include FinishCheckFixture
  include PublicationFixtures
  include UsageRecordsFixture

  FOLD = "<details>\n<summary>Evidence and limitations</summary>\n\n" \
         "**Validation and review:** `validate` passed; local review by codex at `aaaaaaa`.\n</details>"
  LEGACY = "🤖 Codex\n\n## Verification\n\nValidation passed; local review completed at aaaaaaa.\n\n" \
           "#{FOLD}\n\n## Shaka metrics\n\nUsage".freeze
  AUTHOR = "Author text\n\n<details>\n<summary>Example</summary>\n~~~\n</details>\n\n"
  COMMENT = "<!-- Example\n~~~\n-->\n"
  WRAPPED = "<!-- shaka:begin -->\nAuthor text\n<!-- shaka:end -->"

  def publish(github, &) = Shaka::DescriptionState.publish(Shaka::TimingsComment::Run.new, github, &)

  def polish(body) = Shaka::Finish.new(FinishTest::PULL.merge('body' => body)).plan

  def test_current_legacy_and_archived_descriptions
    example = "- ~~~\n  Example command\n  ~~~\n\n"
    [REGION, REGION.sub(VERIFICATION, LEGACY), COMMENT + REGION,
     REGION.sub(VERIFICATION, example + VERIFICATION)].each do |body|
      assert_accepted(body)
    end
  end

  def assert_accepted(body)
    assert_equal 'success', check(body:, comments: [checkpoint]).first['state']
    assert_includes polish(body)['steps'], 'description'
  end

  def archived_legacy
    github = DescriptionUsageArchiveTest::MemoryGitHub.new
    usage = record('codex', 'Old work', responses: Array.new(6000) { |i| "response-#{i}" })
    github.description(body: "#{LEGACY}\n\n#{usage}\n")
    github.stored['body'] = "#{AUTHOR}#{github.stored['body']}".gsub("\n", "\r\n")
    [github, usage]
  end

  def test_an_archived_legacy_description_can_be_refreshed
    github, usage = archived_legacy
    body = github.stored['body']
    assert_includes body, Shaka::UsageArchiveReferences::INVENTORY_PREFIX
    assert_accepted(body)
    publish(github) { |pull| refresh(pull) }
    updated = github.stored['body']
    assert_accepted(updated)
    assert_includes updated, AUTHOR.gsub("\n", "\r\n")
    assert_includes Shaka::UsageArchive.new(github).expand(updated), usage
  end

  def test_restore_the_archive_inventory_before_polish
    github, = archived_legacy
    original = github.stored['body']
    damaged = original.gsub("\r\n", "\n").sub(Shaka::UsageArchiveReferences::INVENTORY, '')
    github.stored['body'] = damaged
    assert_recovery(damaged, [])
    assert_raises(Shaka::Error) { polish(damaged) }
    assert_raises(Shaka::Error) { publish(github) { flunk } }
    assert_equal damaged, github.stored['body']
  end

  def refresh(pull)
    carried, = Shaka::DescriptionState.carry({ 'usage' => { 'records' => [] } }, pull)
    "#{VERIFICATION}\n#{carried.dig('usage', 'carried')}\n"
  end

  def test_an_owned_description_with_a_stale_checkpoint_needs_its_owner
    wip = "<details>\n<summary>WIP Details</summary>\n\n| Field | Value |\n\n</details>"
    body = REGION.sub('Shaka description', wip)
    result, = check(body:, comments: [checkpoint(head: BASE)])
    assert_includes result['description'], 'Stale checkpoint'
    assert_includes result['description'], "/shaka #{URL}"
    assert_includes assert_raises(Shaka::Error) { polish(body) }.message, 'resume'
  end

  MALFORMED = [COMMENT + "~~~\n#{REGION}~~~", "~~~\n#{REGION}", WRAPPED, REGION * 2,
               REGION.sub(VERIFICATION, Shaka::VerificationLine::MARKER),
               REGION.sub(VERIFICATION, "~~~\n#{VERIFICATION}\n~~~"), "~~~\n#{REGION}~~~",
               REGION.sub(VERIFICATION, "🤖 Author\n\n<pre>\n#{LEGACY}\n</pre>"),
               REGION.sub(VERIFICATION, "<pre>\n#{VERIFICATION}\n</pre>"),
               REGION.sub(VERIFICATION, "Excerpt\n#{LEGACY}"), REGION.sub(VERIFICATION, FOLD),
               REGION.sub(VERIFICATION, "🤖 Author\n\n~~~\n#{LEGACY}\n~~~\nMore prose"),
               REGION.sub(VERIFICATION, LEGACY.sub('</details>', ''))].freeze

  def test_malformed_descriptions_block_polish_and_publication_even_with_a_current_checkpoint
    MALFORMED.each do |body|
      github = client(pull_response(body))
      assert_raises(Shaka::Error) { publish(github) { flunk } }
      assert_includes assert_raises(Shaka::Error) { polish(body) }.message, 'usage records'
      [[], [checkpoint], [checkpoint(head: BASE)]].each { |comments| assert_recovery(body, comments) }
    end
  end

  def assert_recovery(body, comments)
    result, = check(body:, comments:)
    assert_equal 'failure', result['state']
    assert_includes result['description'].downcase, 'malformed description'
    assert_includes result['detail'], 'archive references'
    assert_equal 2, result['missing'].size unless comments.first == checkpoint
  end

  def test_removing_only_manual_delimiters_allows_polish_and_keeps_author_text
    body = WRAPPED.lines[1].strip
    assert_includes check(body:, comments: [checkpoint]).first['description'], '/shaka polish'
    assert_includes polish(body)['steps'], 'description'
    assert_published(body)
  end

  def assert_published(body)
    updated = "#{REGION.delete_prefix("Author text\n").strip}\n\n#{body}"
    github = client(pull_response(body), RENDERED, html_response('<p>ok</p>'), pull_response(body),
                    pull_response(updated))
    publish(github) { "#{VERIFICATION}\nShaka description\n" }
    assert_equal updated, sent_body
  end
end

class DescriptionSettingsRecoveryTest < Minitest::Test
  include FinishCheckFixture

  def test_recovering_a_settings_pr_requires_the_full_workflow
    result, = check(body: DescriptionStateTest::WRAPPED, comments: [checkpoint])
    assert_includes result['detail'], "/shaka #{URL} if WIP Details are present or the PR changes Shaka settings"
    repaired = FinishTest::PULL.merge('body' => 'Author text')
    assert_raises(Shaka::Error) { Shaka::Finish.new(repaired, settings_change: true).plan }
  end
end

class DescriptionAccountingRecoveryTest < Minitest::Test
  include UsageRecordsFixture
  include FinishCheckFixture

  def test_damaged_inline_usage_blocks_a_legacy_rewrite_until_restored
    github = DescriptionUsageArchiveTest::MemoryGitHub.new
    records = write_records(github)
    original = github.stored['body']
    github.stored['body'] = original.sub(Shaka::UsageRecords::END_MARK, '')
    assert_refused(github)
    github.stored['body'] = original
    publish(github) { |pull| refresh(pull) }
    assert_records(github, records)
  end

  def publish(github, &) = Shaka::DescriptionState.publish(Shaka::TimingsComment::Run.new, github, &)

  def refresh(pull)
    carried, = Shaka::DescriptionState.carry({ 'usage' => { 'records' => [] } }, pull)
    "#{VERIFICATION}\n#{carried.dig('usage', 'carried')}\n"
  end

  def plan(body) = Shaka::Finish.new(FinishTest::PULL.merge('body' => body)).plan

  def assert_records(github, records) = records.each { assert_includes github.stored['body'], it }

  def write_records(github)
    records = %w[first second].map { |id| record('codex', id, responses: [id]) }
    github.description(body: "#{DescriptionStateTest::LEGACY}\n\n#{records.join("\n\n")}\n")
    records
  end

  def assert_refused(github)
    body = github.stored['body']
    assert_equal 'failure', check(body:, comments: [checkpoint]).first['state']
    assert_raises(Shaka::Error) { plan(body) }
    assert_raises(Shaka::Error) { publish(github) { flunk } }
    assert_equal body, github.stored['body']
  end
end
