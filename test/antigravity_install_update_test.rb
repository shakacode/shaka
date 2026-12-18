# frozen_string_literal: true

require_relative 'antigravity_install_support'

# Verifies an update of an Antigravity installation that shares ~/.agents/skills with Codex. It has its own
# file so the Windows check can run it: .github/windows/product_tests.rb lists whole files.
class AntigravityInstallUpdateTest < Minitest::Test
  include AntigravityInstallSupport

  def test_install_shares_agents_skills_with_codex_without_duplicates_and_updates
    install_antigravity('--agent', 'codex')
    assert_shared_install
    assert_equal 1, installed('--status').scan('  link ').size
    publish_updated_skill
    assert_includes installed('--update'), 'Verified Shaka installation'
    assert_equal 'updated skill', File.read(File.join(skill_link, 'SKILL.md'))
    assert_equal [helper_command], shaka_commands
  end

  private

  def assert_shared_install
    assert_equal File.realpath(@source), File.readlink(skill_link)
    assert_equal 1, recorded_targets.size
    assert_equal [helper_command], shaka_commands
  end

  def recorded_targets = JSON.parse(File.read(File.join(@root, '.git/shaka-install.json'))).fetch('targets')

  def publish_updated_skill
    File.write(File.join(@source, 'SKILL.md'), 'updated skill')
    commit_source
    git('-C', @root, 'push', '-q', 'origin', 'main')
  end
end
