# frozen_string_literal: true

require_relative 'publication_test'
require 'shaka/description_preflight'
require 'shaka/post_implementation/packet'

# A maintainer saw Recommendation: Merge with no hint whether the change was a fix, a feature, or upkeep.
class PublicationChangeTypeTest < Minitest::Test
  HEAD = 'a' * 40
  PULL = { 'head' => { 'sha' => HEAD } }.freeze

  def test_type_follows_the_recommendation
    rendered = render('maintenance: tech debt', 'checkpoint' => { 'head' => HEAD, 'recommendation' => 'Merge' })

    assert_includes rendered, '**Recommendation: Merge** · 🔧 **Maintenance: tech debt** · ⚪ **Risk: not rated yet** · '
  end

  def test_type_shows_before_a_checkpoint_and_beside_open_decisions
    assert_includes render('enhancement for admins'), "\n✨ **Enhancement for admins** · [Code Walkthrough]("

    asking = render('documentation', 'decisions' => ['Which base?'],
                                     'checkpoint' => { 'head' => HEAD, 'recommendation' => 'Revise before merge' })
    assert_includes asking, "\n📝 **Documentation** · [Code Walkthrough]("
    refute_includes asking, 'Recommendation:'
  end

  def test_type_keeps_the_case_of_ci
    assert_includes render('maintenance: tests and CI'), '🔧 **Maintenance: tests and CI**'
  end

  def test_missing_or_unlisted_type_is_refused_with_the_choices
    [nil, 'chore', 'Documentation'].each do |type|
      error = assert_raises(Shaka::Error, type.inspect) { render(type) }
      assert_includes error.message, 'change_type must be one of: bug fix for end users, '
    end
  end

  def test_preflight_refuses_a_missing_type
    content = PublicationRegressionTest.new(name).description_content('intent' => INTENT.except('change_type'))
    assert_includes assert_raises(Shaka::Error) { Shaka::DescriptionPreflight.new(content).call }.message, 'change_type'
  end

  def test_checkpoint_reviewer_receives_the_type
    assert_equal 'bug fix for end users',
                 Shaka::PostImplementationPacket.build(CHECKPOINT_CONTENT).dig('intent', 'change_type')
  end

  private

  def render(type, **changes)
    content = PublicationRegressionTest.new(name).description_content('intent' => INTENT.merge('change_type' => type))
    Shaka::Publication.description(content.merge(changes), nil, PULL)
  end
end
