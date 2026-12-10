# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'review_evidence_fixture'
require 'shaka/local_review'
require 'shaka/merge_review_evidence'
require 'shaka/review_reply'

# Every Ruby reader of review evidence agrees with test/fixtures/review_evidence.yml.
class ReviewEvidenceTableTest < Minitest::Test
  include ReviewEvidenceFixture

  GitHub = Struct.new(:issue_comments) do
    def viewer_login = ACCOUNT
  end

  def test_the_module_reads_each_line
    ATTESTATIONS.each do |row|
      reading = Shaka::ReviewAttestation.read(row['body'])&.to_h&.except(:line)
      assert_equal [row['reading']], [reading&.transform_keys(&:to_s)], row['name']
      assert_equal row['identity'], !Shaka::ReviewAttestation.read_identified(row['body']).nil?, row['name']
    end
  end

  def test_the_module_writes_a_line_its_reader_reads_back
    ATTESTATIONS.filter_map { it['reading'] }.each do |reading|
      line = Shaka::ReviewAttestation.line(**reading.transform_keys(&:to_sym))
      assert_equal reading.merge('line' => line),
                   Shaka::ReviewAttestation.read("Report.\n\n#{line}\n").to_h.transform_keys(&:to_s)
    end
  end

  def test_merge_evidence_accepts_only_identified_readings
    ATTESTATIONS.each do |row|
      expected = row['identity'] ? row['reading'].except('head').merge('reviewed' => row['reading']['head']) : :missing
      assert_equal expected, merge_evidence(row), row['name']
    end
  end

  def test_review_history_owns_only_identified_readings
    history = Shaka::LocalReviewHistory.new(GitHub.new([]))
    ATTESTATIONS.each do |row|
      assert_equal row['identity'], !history.send(:attestation, row['body']).nil?, row['name']
    end
  end

  def test_a_reply_names_the_reviewer_only_from_an_identified_reading
    ATTESTATIONS.each do |row|
      line = Shaka::ReviewReply::Evidence.line(body: row['body'], url: URL)
      next assert(line.start_with?('Responded to'), row['name']) unless row['identity']

      head, reviewer, effort = row['reading'].values_at('head', 'reviewer', 'effort')
      assert_includes line, "by #{reviewer.split('/').first}/UNKNOWN (#{effort}) on `#{head[0, 7]}`", row['name']
    end
  end

  def test_a_report_check_matches_head_reviewer_and_effort
    ATTESTATIONS.select { it['reading'] }.each do |row|
      head, reviewer, effort = row['reading'].values_at('head', 'reviewer', 'effort')
      assert_equal [true, false, false], [closes?(row, head:, reviewer: reviewer.swapcase, effort:),
                                          closes?(row, head:, reviewer:, effort: effort.swapcase),
                                          closes?(row, head: SHAS.values.find { it != head }, reviewer:)], row['name']
    end
  end

  def test_a_report_check_refuses_a_body_without_a_reading
    ATTESTATIONS.reject { it['reading'] }.each do |row|
      refute closes?(row, head: HEAD, reviewer: 'openai/codex'), row['name']
    end
  end

  # String#casecmp? folds one ligature onto another; the report check never did.
  def test_a_report_check_keeps_ligatures_apart
    body = "REVIEWED #{HEAD} BY anthropic/\u{FB03} EFFORT high FINDINGS 0\n"

    refute Shaka::LocalReviewEvidence.valid?(body, head: HEAD, reviewer: "anthropic/f\u{FB01}")
  end

  def test_the_ledger_and_comment_read_the_closing_count
    ATTESTATIONS.each do |row|
      effort, findings = Shaka::ReviewAttestation.closing(row['body'])
      assert_equal [closing_text(row)], [effort && { 'effort' => effort, 'findings' => findings }], row['name']
    end
  end

  def test_the_module_renders_each_marker
    MARKERS.select { it['reviewers'] }.each do |row|
      assert_equal row['line'], Shaka::ReviewAttestation.marker(row['head'], row['reviewers']), row['name']
    end
  end

  def test_a_review_header_holds_any_marker
    MARKERS.each do |row|
      count = Shaka::LocalReviewEvidence.pending_count(review_comment(row['line']))
      assert_equal row['header'], !count.nil?, row['name']
    end
  end

  # A reader with its own pattern drifts from the table; PR #1528 repaired the same drift eight times.
  def test_only_the_module_spells_the_line_or_marker
    lib = File.expand_path('../skills/shaka/lib', __dir__)
    spelled = Dir.glob('**/*.rb', base: lib).reject { it == 'shaka/review_attestation.rb' }.flat_map do |path|
      File.readlines(File.join(lib, path)).each_with_index.filter_map do |text, index|
        "#{path}:#{index + 1}" if !text.match?(/\A\s*#/) &&
                                  text.match?(/REVIEWED|shaka:local-reviewers|EFFORT.{0,40}FINDINGS/)
      end
    end

    assert_empty spelled, 'Read and write review attestations through Shaka::ReviewAttestation.'
  end

  private

  def closes?(row, **) = Shaka::LocalReviewEvidence.valid?(row['body'], **)

  def merge_evidence(row)
    comment = { 'user' => { 'login' => ACCOUNT }, 'html_url' => URL, 'body' => row['body'] }
    found = Shaka::MergeReviewEvidence.new(GitHub.new([comment])).call(row.dig('reading', 'head') || HEAD)
    found.slice('reviewed', 'reviewer', 'effort', 'findings')
  rescue Shaka::MergeReviewEvidence::Missing
    :missing
  end
end
