# frozen_string_literal: true

require_relative 'usage_records_test'
require 'shaka/github'
require 'shaka/description_state'

# Exercise publication, remote recovery, and carry together without a live PR.
class DescriptionUsageArchiveTest < Minitest::Test
  include UsageRecordsFixture

  class MemoryGitHub < Shaka::GitHub
    attr_accessor :stored
    attr_reader :comments, :writes

    def initialize
      super('owner/repo', 42)
      @stored = { 'body' => '', 'head' => { 'sha' => 'a' * 40, 'repo' => { 'full_name' => repository } },
                  'base' => { 'sha' => 'b' * 40, 'repo' => { 'full_name' => repository } } }
      @comments = {}
      @writes = []
    end

    def api(path, method: 'GET', fields: {})
      return @stored.dup if path.end_with?('/pulls/42') && method == 'GET'
      return @stored = @stored.merge('body' => fields.fetch(:body)) if method == 'PATCH'
      return @comments.fetch(path.split('/').last.to_i) if method == 'GET'

      @writes << path
      id = @comments.size + 1
      @comments[id] = { 'id' => id, 'body' => fields.fetch(:body),
                        'issue_url' => 'https://api.github.com/repos/owner/repo/issues/42' }
    end

    def markdown(body) = "<p>Summary.</p>#{'<table><tr><td>Usage</td></tr></table>' * body.scan('| ---').size}"
  end

  def large_record
    record('codex', 'Measured implementation', responses: Array.new(6000) { |i| "response-#{i}" })
  end

  def test_oversized_description_publishes_and_a_new_client_restores_before_carry
    github = MemoryGitHub.new
    github.description(body: "#{large_record}\n")
    assert_operator github.stored['body'].length, :<=, 65_536
    assert_includes github.stored['body'], 'Usage archive:'
    assert_carry_recovery(github)
  end

  def test_archived_accounting_survives_an_edit_with_windows_line_endings
    github = MemoryGitHub.new
    github.description(body: "#{large_record}\n")
    github.stored['body'] = github.stored['body'].gsub("\n", "\r\n")
    assert_carry_recovery(github)
  end

  def test_an_older_owned_description_can_refresh_with_its_accounting
    github = MemoryGitHub.new
    [large_record, record('codex', 'Original accounting', responses: ['old'])].each do |original|
      refresh_older(github, original)
    end
  end

  def refresh_older(github, original)
    note = "<details>\n<summary>WIP Details</summary>\n\nOwned\n\n</details>"
    github.description(body: "🤖 Codex\n\n## Evidence and cost\n\n#{original}\n#{note}\n")
    github.stored['body'] = "Author text\n#{github.stored['body']}".gsub("\n", "\r\n")
    fresh = record('claude-code', 'Independent review', responses: ['new'], contribution: 'review')
    Shaka::DescriptionState.publish(Shaka::TimingsComment::Run.new, github) do |pull|
      "#{Shaka::VerificationLine::MARKER}\n#{Shaka::VerificationLine::UNKNOWN}\n#{refreshed_body(fresh, pull)}"
    end
    assert_refreshed(github)
  end

  def assert_refreshed(github)
    assert_includes github.stored['body'], 'Author text'
    restored = Shaka::UsageArchive.new(github).expand(github.stored['body'])
    assert_equal 2, Shaka::UsageRecords.parsed_blocks(restored).size
  end

  def assert_carry_recovery(github)
    fresh = record('claude-code', 'Independent review', responses: ['review-response'], contribution: 'review')
    github.description do |pull|
      refreshed_body(fresh, pull)
    end
    assert_includes github.stored['body'], 'Independent review'
    restored = Shaka::UsageArchive.new(github).expand(github.stored['body'])
    assert_equal 2, Shaka::UsageRecords.parsed_blocks(restored).size
  end
  private :assert_carry_recovery

  def refreshed_body(fresh, pull)
    carried, stats = Shaka::DescriptionState.carry(described(fresh), pull)
    assert_equal 1, stats['retained']
    "#{carried.fetch('details').first.fetch('body')}\n"
  end
  private :refreshed_body

  def test_missing_archive_prevents_the_description_builder_and_all_writes
    github = MemoryGitHub.new
    github.description(body: "#{large_record}\n")
    original = github.stored['body']
    github.comments.delete(1)
    assert_raises(Shaka::Error) { github.description { flunk 'Must restore accounting before building a replacement.' } }
    assert_equal original, github.stored['body']
  end

  def test_a_concurrent_edit_prevents_archive_uploads
    github = MemoryGitHub.new
    github.define_singleton_method(:markdown) do |body|
      @stored['body'] = 'Concurrent human edit.'
      super(body)
    end
    assert_raises(Shaka::Error) { github.description(body: "#{large_record}\n") }
    assert_empty github.writes
    assert_equal 'Concurrent human edit.', github.stored['body']
  end

  def test_an_archive_upload_failure_does_not_replace_the_description
    github = MemoryGitHub.new
    github.define_singleton_method(:api) do |path, **options|
      raise Shaka::Error, 'Upload unavailable.' if options[:method] == 'POST' && @comments.any?

      super(path, **options)
    end
    assert_raises(Shaka::Error) { github.description(body: "#{large_record}\n") }
    assert_empty github.stored['body']
    assert_equal 1, github.comments.size
  end
end
