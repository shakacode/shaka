# frozen_string_literal: true

require_relative 'cli_description_risk_test'

# Proves the real description command reads the linked review's totals from its published comment.
class CliDescriptionReviewTotalsTest < Minitest::Test
  include CliOpeningCheckFakes

  ROOT = CliDescriptionRiskTest::ROOT
  SUMMARY = CliDescriptionRiskTest::SUMMARY
  HEAD = CliDescriptionRiskTest::HEAD
  URL = 'https://github.com/owner/repo/pull/1#issuecomment-8'
  BODY = [
    "<!-- shaka:reply:local-review-loop-cccccccccccc-abcdef123456 -->\n# Local Adversarial Review",
    '<!-- shaka:local-reviewers {} -->', '**Reviewed revision:** `ccccccc`', '**Outcome:** No open findings.',
    '<!-- shaka:review-tally {"commits":3,"reviewers":2,"findings":{"fixed":4},"nits":0} -->',
    "REVIEWED #{HEAD} BY codex PROVIDER openai EFFORT low FINDINGS 0"
  ].join("\n\n").freeze

  def description_content
    content = super.merge('checkpoint' => { 'head' => HEAD }, 'review' => URL)
    content['verification'] = content.fetch('verification').merge('council' => 'Advisory. One suggestion accepted.')
    content
  end

  def fake_gh
    risk = CliDescriptionRiskTest.new(name)
    review = risk.comments.first.merge('id' => 8, 'html_url' => URL, 'body' => BODY)
    lookup = "when 'repos/owner/repo/issues/comments/8' then puts #{JSON.generate(review).inspect}\n"
    risk.fake_gh.sub("when 'markdown'") { |markdown| "#{lookup}#{markdown}" }
  end

  def test_the_section_links_the_review_with_its_totals
    Dir.mktmpdir do |dir|
      _output, error, status = run_description(dir, ref: true)

      assert_predicate status, :success?, error
      risk = File.read(File.join(dir, 'published.md')).split('## Risk and review').last.split('## Verification').first
      assert_includes risk, '**Linked code review:** 4 defects and risks, all resolved: 4 fixed. ' \
                            "[3 rounds · 2 reviewers](#{URL})."
      assert_includes risk, '**Council:** Advisory. One suggestion accepted.'
    end
  end
end
