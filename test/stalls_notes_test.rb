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

    extra_row = HandoffFixtures.description(RUNNING).sub(/^(\| Next action \|.*\n)/, "\1| Stopped because | paused |\n")

    assert_empty posts([doubled, unclosed, extra_row].map { pull(body: it, comments: marker) })
  end
end
