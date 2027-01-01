# frozen_string_literal: true

require_relative 'publication_test'
require 'shaka/prose_limits'
require 'shaka/supplied_prose'

# Small-PR descriptions were refused for words the helper wrote: its identity, links, metrics and risk lines took
# about 30% of the limit, and a higher risk rating took more (issue #1336). The length limit now counts the prose the
# agent supplied, so the same text fits whatever the rating.
class SuppliedProseTest < Minitest::Test
  def test_council_note_counts_toward_the_description_budget
    assert_equal 3, Shaka::SuppliedProse.words('verification' => { 'council' => 'Advisory. Two reviewers.' })
  end

  def test_counts_the_authors_words_without_the_helpers_labels
    content = { 'summary' => 'Count `these words` here.',
                'intent' => INTENT.merge('task_understanding' => { 'goal' => 'One two.', 'done_when' => 'Three.' }),
                'verification' => VERIFICATION.merge('summary' => 'See [the run](https://example.com/a/b).') }

    # Summary 4, why 8, scope 6, leaves out 4, safe because 7, goal 2, done when 1, verification 3: a link's address
    # joins its last word.
    assert_equal 35, Shaka::SuppliedProse.words(content)
  end

  # Every word-bearing token counts as written; Markdown and HTML are not interpreted, so nothing can hide words.
  def test_markup_is_not_interpreted
    body = "Two ![a diagram](u).\n\n<details>\n<summary>Label</summary>\n\nHidden.\n\n</details>\n\n" \
           "```sh\nx=`printf one`\n```\n\n| --- | --- |"
    content = { 'summary' => 'One.', 'sections' => [{ 'heading' => 'Heading words', 'body' => body }] }

    assert_equal 13, Shaka::SuppliedProse.words(content)
  end

  # Shaka's publisher attribution writes the note, so it is helper text.
  def test_the_publisher_note_does_not_count
    assert_equal 1, Shaka::SuppliedProse.words('summary' => 'One.', 'publisher_note' => 'Two more words.')
  end

  # The Task line shows the agent's reason when it leaves out the task link.
  def test_a_reason_for_omitting_the_task_link_counts
    content = { 'summary' => 'One.', 'provenance' => { 'task_source' => 'description',
                                                       'task_url_omission_reason' => 'Private tracker.' } }

    assert_equal 3, Shaka::SuppliedProse.words(content)
  end

  def test_the_same_supplied_prose_fits_whatever_the_helper_adds
    content = { 'summary' => sentence(30), 'intent' => INTENT, 'verification' => VERIFICATION }
    limits = Shaka::ProseLimits.new.with_supplied(content)
    helper = Array.new(10) { "<p>#{sentence(30)}</p>" }.join

    limits.verify!("<p>#{sentence(30)}</p>", kind: :description, changed_lines: 6)
    limits.verify!("<p>#{sentence(30)}</p>#{helper}", kind: :description, changed_lines: 6)
  end

  def test_the_refusal_reports_only_the_words_the_author_can_change
    content = { 'summary' => Array.new(6) { sentence(30) }.join(' '), 'intent' => INTENT,
                'verification' => VERIFICATION }
    helper = Array.new(10) { "<p>#{sentence(30)}</p>" }.join

    error = assert_raises(Shaka::Error) do
      Shaka::ProseLimits.new.with_supplied(content).verify!(helper, kind: :description, changed_lines: 6)
    end

    assert_includes error.message, 'the prose you supplied has 205 words (limit 174 for 6 changed lines), 31 words over'
  end

  def test_sentences_the_helper_writes_still_meet_the_sentence_limit
    limits = Shaka::ProseLimits.new.with_supplied('summary' => 'Short.', 'intent' => {}, 'verification' => {})

    error = assert_raises(Shaka::Error) { limits.verify!("<p>#{sentence(36)}</p>", kind: :description, changed_lines: 6) }

    assert_includes error.message, 'a sentence has 36 words (limit 35)'
  end

  def test_a_walkthrough_still_counts_all_its_visible_prose
    limits = Shaka::ProseLimits.new.with_supplied('summary' => 'Short.')
    wall = Array.new(7) { "<p>#{sentence(30)}</p>" }.join

    error = assert_raises(Shaka::Error) { limits.verify!(wall, kind: :walkthrough, changed_lines: 6) }

    assert_includes error.message, 'the visible prose has 210 words'
  end

  private

  def sentence(words) = "Alpha #{Array.new(words - 2, 'word').join(' ')} end."
end

# Every word an author supplies that a reader sees must count, or a new field escapes the limit.
class SuppliedProseCoverageTest < Minitest::Test
  HEAD = 'a' * 40
  # A high rating adds the most helper text to the description.
  HIGH = { 'rating' => 'high', 'level' => 'high', 'areas_hit' => [], 'medium_areas_hit' => [], 'paths_read' => true,
           'max_risk' => 'low', 'reasons' => ['Changes who may merge.'],
           'url' => 'https://github.com/owner/repo/pull/1#issuecomment-9' }.freeze
  # Structured fields the helper validates, links or renders itself are not prose the author writes.
  STRUCTURED = %w[identity publisher_note walkthrough deployment provenance usage head recommendation path when
                  change_type].freeze
  FOCUS = { 'path' => 'lib/merge.rb', 'reason' => 'compares the queue base.' }.freeze

  def test_every_visible_supplied_field_is_counted
    content = marked(rich_content)
    rendered = rough_html(Shaka::Publication.description(content, nil, pull))
    visible = marks(Shaka::VisibleProse.new(rendered).paragraphs.join(' '))
    counted = marks(Shaka::SuppliedProse.text(content))

    refute_empty visible
    assert_empty visible - counted, 'a supplied field renders visibly but is not counted'
  end

  private

  def pull = { 'head' => { 'sha' => HEAD }, 'shaka_risk' => HIGH }

  def rich_content # rubocop:disable Metrics/MethodLength
    intent = INTENT.merge('user_impact' => 'Impact.', 'root_cause' => 'Cause.',
                          'task_understanding' => { 'goal' => 'Goal.', 'done_when' => 'Done.' },
                          'review_focus' => [FOCUS])
    { 'identity' => PublicationRegressionTest::IDENTITY, 'publisher_note' => 'Note.', 'summary' => 'A summary.',
      'walkthrough' => PublicationRegressionTest::WALKTHROUGH, 'deployment' => 'none',
      'steps_besides_merging' => [{ 'when' => 'after merge', 'step' => 'Step.', 'who' => 'Who.', 'where' => 'Where.',
                                    'verify' => 'Verify.' }],
      'decisions' => ['Decide.'],
      'checkpoint' => { 'head' => HEAD, 'recommendation' => 'Merge', 'next_action' => 'Next.' },
      'intent' => intent, 'risk_record' => { 'summary' => 'Record.', 'body' => 'Record body.' },
      'verification' => VERIFICATION.merge('summary' => 'Ran `x`.', 'not_verified' => 'Gap.',
                                           'merge_limitations' => 'Limit.'),
      'sections' => [{ 'heading' => 'Notes', 'body' => 'Section.' }],
      'table' => { 'columns' => %w[Check], 'rows' => [%w[Row.]] },
      'details' => [{ 'summary' => 'Fold.', 'body' => 'Fold body.' }],
      'provenance' => PUBLIC_PROVENANCE, 'usage' => PublicationRegressionTest::USAGE_OBJECT }
  end

  # Each supplied prose string gains a unique marker word, so a visible one can be traced to its field.
  def marked(value, path = [])
    case value
    when Hash then value.to_h { |key, item| [key, prose_key?(key) ? marked(item, path + [key]) : item] }
    when Array then value.each_with_index.map { |item, index| marked(item, path + [index]) }
    when String then "Mark#{path.join.hash.abs.to_s(36)}x #{value}"
    else value
    end
  end

  def prose_key?(key) = !STRUCTURED.include?(key)

  def marks(text) = text.scan(/Mark[0-9a-z]+x/).uniq

  # Enough of GitHub's rendering for VisibleProse: headings and tables become their hidden tags, other blocks
  # paragraphs.
  def rough_html(markdown)
    markdown.split(/\n\s*\n/).map do |block|
      next block if block.start_with?('<')
      next "<h2>#{block}</h2>" if block.start_with?('#')
      next '<table></table>' if block.start_with?('|')

      "<p>#{block}</p>"
    end.join("\n")
  end
end
