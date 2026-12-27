# frozen_string_literal: true

require_relative 'test_helper'
require 'yaml'

# The Windows check sets up Ruby without compiler tools and falls back to the full setup, which can
# compile gems when the gem cache is empty.
class WindowsWorkflowRubySetupTest < Minitest::Test
  DOCS_GATE = "steps.changes.outputs.docs_only != 'true'"

  def setup
    workflow = YAML.load_file(File.expand_path('../.github/workflows/windows.yml', __dir__))
    steps = workflow.dig('jobs', 'exercise', 'steps')
    first = steps.index { |step| step['id'] == 'changes' } + 1
    @quick, @full, @check = steps[first, 3]
  end

  def test_tries_the_quick_setup_first_and_lets_it_fail
    assert_equal ['quick-ruby', true, DOCS_GATE], @quick.values_at('id', 'continue-on-error', 'if')
    assert_equal 'none', @quick.dig('with', 'windows-toolchain')
  end

  def test_sets_up_again_with_compiler_tools_when_the_quick_setup_fails
    assert_equal "steps.quick-ruby.outcome == 'failure'", @full['if']
    refute @full['with'].key?('windows-toolchain')
    refute @full.key?('continue-on-error')
  end

  # The minor version alone selects the Ruby already on the runner instead of downloading the pinned one.
  def test_both_setups_use_the_same_action_ruby_and_gem_cache
    minor = File.read(File.expand_path('../.ruby-version', __dir__))[/\A\d+\.\d+/]

    assert_equal @quick['uses'], @full['uses']
    assert_equal({ 'ruby-version' => minor, 'bundler-cache' => true }, @full['with'])
    assert_equal @full['with'], @quick['with'].except('windows-toolchain')
  end

  # Later steps run only after this one succeeds, so a setup without its gems stops here.
  def test_later_steps_wait_for_a_check_of_the_installed_gems
    assert_equal ['ruby', DOCS_GATE, 'bundle check'], @check.values_at('id', 'if', 'run')
  end
end
