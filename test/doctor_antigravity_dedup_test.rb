# frozen_string_literal: true

require_relative 'doctor_companion_skills_support'

# Antigravity loads a skill once per resolved folder, so links across its skill folders and
# enabled plugins that resolve to one folder do not count as duplicates.
class DoctorAntigravityDedupTest < Minitest::Test
  include CompanionSkillsSupport

  HEALTHY = '[HEALTHY] Companion skills — no duplicate names or broken links'

  def test_links_to_one_skill_folder_count_once
    skill('shared/shaka')
    link('shared/shaka', '.gemini/config/skills/shaka')
    link('shared/shaka', '.agents/skills/shaka')
    assert_includes report, "#{HEALTHY} in 2 skill folder(s)"
  end

  def test_a_link_to_the_other_folders_copy_counts_once
    skill('.agents/skills/shaka')
    link('.agents/skills/shaka', '.gemini/config/skills/shaka')
    antigravity_plugin('pack', skills: [])
    link('.agents/skills/shaka', '.gemini/config/plugins/pack/skills/shaka')
    assert_includes report, HEALTHY
  end

  def test_a_distinct_copy_beside_linked_copies_is_reported
    skill('shared/review')
    link('shared/review', '.gemini/config/skills/review')
    link('shared/review', '.agents/skills/review')
    antigravity_plugin('pack', skills: %w[review])
    broken_link('.agents/skills/gone')
    text = report
    assert_includes text, 'Antigravity loads 1 skill name(s) twice: review (~/.gemini/config/skills, pack plugin)'
    assert_includes text, '1 skill link(s) point nowhere: ~/.agents/skills/gone'
  end

  private

  def link(target, relative)
    path = File.join(@home, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.symlink(File.join(@home, target), path)
  end
end
