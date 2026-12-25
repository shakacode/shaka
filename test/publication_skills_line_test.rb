# frozen_string_literal: true

require 'cgi'
require_relative 'publication_test'
require 'shaka/prose_limits'

# The Skills used line shows skill names to a reader who opens nothing; the folded table keeps the rest.
class PublicationSkillsLineTest < Minitest::Test
  SHAKA = { 'name' => 'shaka', 'source' => 'ShakaCode/shaka' }.freeze

  def test_each_skill_besides_shaka_shows_once_above_the_fold
    visible = above_fold([skill(SHAKA), skill, skill('phase' => 'review'), skill('name' => 'to-spec')])

    assert_includes visible, "\n\n**Skills used:** <code>pstack-investigate</code>, <code>to-spec</code>\n\n"
    refute_includes visible, 'Investigated the failing parser'
  end

  def test_no_line_shows_without_a_skill_besides_shaka
    [nil, [], [skill(SHAKA)]].each { |records| refute_includes above_fold(records), '**Skills used:**' }
  end

  # GitHub would show __lint__ as a bold second "lint" if the name reached it as Markdown.
  def test_names_stay_literal
    names = ['lint', '__lint__', '</details>', 'a`b']
    line = above_fold(names.map { |name| skill('name' => name) })[/^\*\*Skills used:\*\* (.*)$/, 1]
    shown = line.scan(%r{<code>([^<_`]*)</code>}).flatten

    assert_equal(names, shown.map { |name| CGI.unescapeHTML(name) })
  end

  # A long list would read as one sentence past the prose limit, and nothing the agent wrote could be shortened.
  def test_a_long_list_ends_with_a_count
    names = Array.new(40) { |index| "skill-#{index}" }
    line = above_fold(names.map { |name| skill('name' => name) })[/^\*\*Skills used:\*\* .*$/]

    assert line.end_with?('<code>skill-7</code>, and 32 more'), line
    assert_nil Shaka::ProseLimits.new.verify!("<p>#{line}</p>", kind: :description, changed_lines: nil)
    assert_includes above_fold(names.first(8).map { |name| skill('name' => name) }), "<code>skill-7</code>\n"
  end

  private

  def above_fold(records)
    content = PublicationRegressionTest.new(:unused).description_content('skills_used' => records)
    Shaka::Publication.description(content).split('<summary>🤙 Shaka details</summary>').first
  end

  def skill(changes = {})
    { 'name' => 'pstack-investigate', 'source' => 'PStack', 'revision' => 'UNKNOWN',
      'phase' => 'implementation', 'contribution' => 'Investigated the failing parser',
      'evidence' => 'agent-reported', 'corroboration' => nil }.merge(changes)
  end
end
