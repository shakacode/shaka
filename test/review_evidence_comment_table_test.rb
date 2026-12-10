# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'review_evidence_fixture'
require 'tempfile'
require 'shaka/local_review'

# A published review round reads its report's closing line as test/fixtures/review_evidence.yml records.
class ReviewEvidenceCommentTableTest < Minitest::Test
  include ReviewEvidenceFixture

  # The comment keeps the count as written and closes with the reviewer's own line.
  def test_a_published_round_shows_the_count_and_line_as_written
    ATTESTATIONS.select { it['identity'] }.each do |row|
      body = published_round(row['body'])
      assert_includes body, "· #{count_text(row)}</summary>", row['name']
      assert body.rstrip.end_with?("\n#{row['body'].strip}".lines.last), row['name']
    end
  end

  def test_a_round_refuses_a_report_without_a_reading
    ATTESTATIONS.reject { it['reading'] }.each do |row|
      assert_raises(Shaka::Error, row['name']) { published_round(row['body']) }
    end
  end

  private

  def count_text(row)
    count = closing_text(row).fetch('findings')
    "#{count} #{count == '1' ? 'finding' : 'findings'}"
  end

  def nits(count)
    Array.new(count) do |index|
      { 'id' => "F#{index + 1}", 'summary' => 'Missing test', 'class' => 'nit', 'disposition' => 'documented' }
    end
  end

  # One round whose report is text, with a documented nit for each finding it counts.
  def published_round(text)
    reading = Shaka::ReviewAttestation.read(text)
    Tempfile.create(['report-', '.md']) do |file|
      file.write(text)
      file.close
      Shaka::LocalReviewComment.render('rounds' => [{ 'head' => reading&.head || HEAD, 'report' => file.path,
                                                      'reviewer' => reading&.reviewer || 'openai/codex',
                                                      'findings' => nits(reading&.findings || 0) }])
    end
  end
end
