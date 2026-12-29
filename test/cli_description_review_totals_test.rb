# frozen_string_literal: true

require_relative 'cli_description_risk_test'
require_relative 'publication_review_history_test'

# Exercise the real publisher, archive writer and description command together.
class CliDescriptionReviewTotalsTest < Minitest::Test
  include ReviewHistoryFixture
  include CliOpeningCheckFakes

  ROOT = CliDescriptionRiskTest::ROOT
  SUMMARY = CliDescriptionRiskTest::SUMMARY
  HEAD = CliDescriptionRiskTest::HEAD

  def description_content
    content = super.merge('checkpoint' => { 'head' => HEAD }, 'review' => URL)
    content['verification'] = content.fetch('verification').merge('council' => 'Advisory. One suggestion accepted.')
    content
  end

  def chain
    finding = DEFECT.merge('disposition' => 'open', 'summary' => 'Finding on a reviewed commit.')
    first = ledger(3, panel(EARLIER, findings: [finding]))
    latest = ledger(5, panel(HEAD, findings: [finding]), earlier: [first])
    # The fake Markdown renderer counts literal tags even in code spans. Insert the example after rendering.
    latest['body'].sub!('Finding on a reviewed commit.', 'Missing `<details>` tag.')
    archive!(first)
    @unavailable ? [latest] : [latest, first]
  end

  def fake_gh
    lookup = chain.map do |review|
      "when 'repos/owner/repo/issues/comments/#{review['id']}' then puts #{JSON.generate(review).inspect}\n"
    end.join
    CliDescriptionRiskTest.new(name).fake_gh.sub("when 'markdown'") { |markdown| "#{lookup}#{markdown}" }
  end

  def risk_section
    Dir.mktmpdir do |dir|
      _output, error, status = run_description(dir, ref: true)

      assert_predicate status, :success?, error
      File.read(File.join(dir, 'published.md')).split('## Risk and review').last.split('## Verification').first
    end
  end

  def test_section_distinguishes_earlier_and_latest_findings
    risk = risk_section
    assert_includes risk, "**1 finding needs attention**. **Earlier reviews flagged open findings**. [2 rounds](#{URL})"
    assert_includes risk, 'Latest review: 2 reviewers. 1 defect or risk: 1 open.'
    assert_includes risk, '**Council:** Advisory. One suggestion accepted.'
  end

  def test_unavailable_history_keeps_the_latest_result
    @unavailable = true
    assert_includes risk_section, "**1 finding needs attention**. Incomplete review history. [1 round](#{URL})"
  end
end
