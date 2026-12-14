# frozen_string_literal: true

require_relative 'stalls_helper'

# A description the check cannot read as exactly one WIP note neither posts nor clears an alert.
class StallsNotesTest < Minitest::Test
  include StallsHelper

  # Two notes can disagree, even when the first lost its closing and reads as one note through the second.
  def test_two_wip_notes_leave_an_earlier_alert_untouched
    paused = HandoffFixtures.description(RUNNING.merge('stopped_because' => 'paused'))
    second = "#{paused[%r{<details>\n<summary>WIP Details.*?</details>}m]}\n<!-- shaka:end -->"
    doubled = HandoffFixtures.description(RUNNING).sub('<!-- shaka:end -->', second)
    unclosed = HandoffFixtures.description(RUNNING).gsub("\n\n</details>", "\n</details>")
                              .sub('<!-- shaka:end -->', second)

    spaced = HandoffFixtures.description(RUNNING).sub('<!-- shaka:end -->',
                                                      second.sub('WIP Details</summary>', 'wip  Details </summary>'))

    assert_empty posts([doubled, unclosed, spaced].map { pull(body: it, comments: marker) })
  end

  # The reader takes the first stop row, so a row or table added after the fields, however written, makes the
  # note unreadable.
  def test_a_second_stop_row_leaves_an_earlier_alert_untouched
    note = HandoffFixtures.description(RUNNING)
    second_table = "\n| Field | Value |\n| --- | --- |\n| Stopped because | paused |"
    rows = ['| Stopped because | paused |', '|Stopped because|paused|', '  | Stopped because | paused |',
            'Stopped because | paused', second_table]
    extra_rows = rows.map do |row|
      note.sub(/^\| Next action \|.*\n/) { "#{it}#{row}\n" }
    end

    assert_empty posts(extra_rows.map { pull(body: it, comments: marker) })
  end

  # A stop row in another table, such as the evidence table, is not part of the note.
  def test_a_stop_row_outside_the_note_does_not_hide_it
    table = "| Stopped because | Expected result |\n| --- | --- |\n| paused | skipped |"
    body = HandoffFixtures.description(RUNNING).sub('## Verification', "## Verification\n\n#{table}")

    assert_equal [1528], numbers(scan([pull(body:)]))
  end
end
