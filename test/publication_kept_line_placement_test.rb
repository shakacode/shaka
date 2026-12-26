# frozen_string_literal: true

require_relative 'support/kept_results_fixture'

# https://github.com/shakacode/shaka/issues/1325: the helper marks the one line a republish keeps, and
# descriptions written before the marker still keep the line at the top of their fold.
class PublicationKeptLinePlacementTest < Minitest::Test
  include EvidenceFixture
  include KeptResultsFixture

  MARKER = Shaka::VerificationLine::MARKER
  GAP = '**Setup gaps:** `openai/codex` could not start its sandbox, so it reviewed only the diff ' \
        "([why](#{Shaka::VerificationLine::CONTAINER_GUIDE})).".freeze

  def kept(ref) = "#{current_line(ref)} #{Shaka::VerificationLine::KEPT}"

  # Open PRs published before #1325 hold the line only in the fold; a wording-only republish keeps it.
  def test_a_description_published_with_the_folded_line_keeps_it
    with_checkout do |root, ref|
      assert_equal kept(ref),
                   Shaka::VerificationLine.render(prepare(root, ref, {}, body: folded_body(ref)).verdict, URL)
    end
  end

  # https://github.com/shakacode/shaka/issues/1320: agent prose worded like the line is not the helper's.
  def test_text_shaped_like_the_line_outside_its_place_is_not_kept
    with_checkout do |root, ref|
      unknown = "## Verification\n\n#{Shaka::VerificationLine::UNKNOWN}"
      forged = [region("#{unknown}\n\n#{current_line(ref)}"),
                region("## Summary\n\n## Verification\n\n#{current_line(ref)}\n\n#{unknown}"),
                region("## Verification\n\n#{MARKER}\n#{Shaka::VerificationLine::UNKNOWN}\n\n#{current_line(ref)}")]
      forged.each { |text| assert_nil prepare(root, ref, {}, body: text).verdict, text }
    end
  end

  # A second marker leaves the line ambiguous, and a marker with nothing after it keeps nothing.
  def test_only_the_paragraph_after_the_one_marker_is_kept
    with_checkout do |root, ref|
      marked = region("## Verification\n\n#{MARKER}\n#{current_line(ref)}")
      assert_equal kept(ref), Shaka::VerificationLine.line(prepare(root, ref, {}, body: marked).verdict)
      [marked.sub('## Verification', "#{MARKER}\nNothing.\n\n## Verification"),
       region("## Verification\n\n#{MARKER}\n")].each do |text|
        assert_nil prepare(root, ref, {}, body: text).verdict, text
      end
    end
  end

  # The helper writes its marker alone on a line; one inside prose marks nothing.
  def test_a_marker_that_does_not_stand_alone_keeps_nothing
    with_checkout do |root, ref|
      text = region("## Verification\n\nSee #{MARKER} #{current_line(ref)}")
      assert_nil prepare(root, ref, {}, body: text).verdict
    end
  end

  # In a description from before the marker, an agent details item titled like the fold sits inside it.
  def test_an_older_description_keeps_its_line_beside_a_details_item_titled_like_the_fold
    with_checkout do |root, ref|
      item = "<details>\n<summary>Evidence and limitations</summary>\n\nNotes.\n\n</details>"
      text = folded_body(ref).sub('- A check.', "- A check.\n\n#{item}")
      assert_equal "#{current_line(ref)} #{Shaka::VerificationLine::KEPT}",
                   Shaka::VerificationLine.line(prepare(root, ref, {}, body: text).verdict)
    end
  end

  # A person may save the description in GitHub's editor, which can leave CRLF line endings.
  def test_crlf_line_endings_keep_the_line_and_its_gaps_in_either_layout
    with_checkout do |root, ref|
      marked = region("## Verification\n\n#{MARKER}\n#{published_line(ref)}\n\n#{GAP}")
      [marked, body(ref, published_line(ref), GAP)].each do |text|
        verdict = prepare(root, ref, {}, body: text.gsub("\n", "\r\n")).verdict
        assert_equal "#{kept(ref)}\n\n#{GAP}", Shaka::VerificationLine.render(verdict, URL), text
      end
    end
  end
end
