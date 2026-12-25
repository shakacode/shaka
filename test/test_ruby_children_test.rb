# frozen_string_literal: true

require_relative 'test_helper'
require 'rbconfig'

# bin/validate runs the tests under bundle exec, and every helper, fake gh, and reviewer
# stub a test starts is a Ruby process. Each one reloaded Bundler, which took most of its
# startup time and made local validation several times slower than the tests themselves.
# RubyGems came next: without it, a stub starts in about a quarter of the time.
module SpawnedRuby
  private

  def spawned_ruby_defines?(name)
    output, status = Open3.capture2e(RbConfig.ruby, '-e', "print defined?(#{name}).inspect")
    assert_predicate status, :success?, output

    output != 'nil'
  end
end

class TestRubyChildrenTest < Minitest::Test
  include SpawnedRuby

  def test_a_spawned_ruby_does_not_load_bundler
    skip 'Only a run under bundle exec has a Bundler environment to inherit' unless defined?(Bundler)

    refute spawned_ruby_defines?('Bundler')
  end

  def test_a_spawned_ruby_does_not_load_rubygems
    refute spawned_ruby_defines?('Gem')
  end

  # Windows-only tests start scripts that use it, so a run elsewhere would not notice it missing.
  def test_a_spawned_ruby_still_has_rbconfig
    assert spawned_ruby_defines?('RbConfig')
  end
end

class TestRubyChildrenWithGemsTest < Minitest::Test
  include SpawnedRuby
  include WithRubyGems

  def test_commands_can_load_rubygems_when_a_test_needs_them
    assert spawned_ruby_defines?('Gem')
  end
end
