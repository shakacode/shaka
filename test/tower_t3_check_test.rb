# frozen_string_literal: true

require_relative 'test_helper'
require 'shaka/hosts/t3_code'

# Issue #1683: these towers cannot work inside T3 Code, so their first stop names the one that can.
class TowerT3CheckTest < Minitest::Test
  SKILLS = File.expand_path('../skills', __dir__)

  %w[rct mct rct-claude mct-claude rct-antigravity mct-antigravity].each do |name|
    define_method("test_#{name.tr('-', '_')}_stops_first_in_t3_code_and_names_its_command") do
      role = name[/\A[rm]ct/]
      source = File.read(File.join(SKILLS, name, 'SKILL.md'), encoding: 'UTF-8')
      first_stop = source.split(/\n{2,}/).find { |paragraph| paragraph.include?('setup error') }

      assert_includes first_stop,
                      "`#{role.upcase} setup error: this is T3 Code. " \
                      "Run $#{role}-t3 here (/#{role}-t3 in Antigravity).`"
      assert_includes first_stop, '`If that command is missing, install it with --with-t3-towers.`'
      Shaka::T3Code::MARKERS.each { |marker| assert_includes first_stop, "`#{marker}`" }
    end
  end
end
