# frozen_string_literal: true

require_relative 'doctor_companion_skills_support'

# Antigravity loads a skill once per resolved folder and skips the ~/.agents/skills names that
# ~/.gemini/config/skills.json excludes, so doctor counts neither as a duplicate.
class DoctorAntigravitySkillSettingsTest < Minitest::Test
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

  def test_excluded_agents_skill_is_not_a_duplicate
    skill('.agents/skills/cloudflare')
    link('.agents/skills', 'skills-link')
    antigravity_plugin('cloudflare', skills: %w[cloudflare])
    ['~/.agents/skills', '~/.agents/skills/', File.join(@home, '.agents/skills'), '../../.agents/skills',
     '~/skills-link'].each do |path|
      settings({ 'path' => path, 'exclude' => %w[wrangler cloudflare] })
      assert_includes report, HEALTHY, path
    end
  end

  def test_symlink_parent_traversal_does_not_match_agents_skills
    skill('.agents/skills/review')
    antigravity_plugin('pack', skills: %w[review])
    FileUtils.mkdir_p(File.join(@home, 'other/subdir'))
    FileUtils.mkdir_p(File.join(@home, 'other/skills'))
    link('other/subdir', '.agents/alias')
    settings({ 'path' => '~/.agents/alias/../skills', 'exclude' => %w[review] })
    assert_includes report, 'Antigravity loads 1 skill name(s) twice: review (~/.agents/skills, pack plugin)'
  end

  def test_a_name_kept_by_any_matching_entry_is_still_counted
    skill('.agents/skills/cloudflare')
    antigravity_plugin('cloudflare', skills: %w[cloudflare])
    settings({ 'path' => '~/.agents/skills', 'exclude' => %w[cloudflare] }, { 'path' => '~/.agents/skills' })
    assert_includes report, 'Antigravity loads 1 skill name(s) twice: cloudflare'
  end

  def test_exclusions_for_other_folders_do_not_apply
    skill('.agents/skills/cloudflare')
    skill('.gemini/config/skills/review')
    antigravity_plugin('cloudflare', skills: %w[cloudflare review])
    settings({ 'path' => '~/elsewhere', 'exclude' => %w[cloudflare] },
             { 'path' => '~/.agents/skills', 'exclude' => %w[review] })
    assert_includes report, 'Antigravity loads 2 skill name(s) twice: ' \
                            'cloudflare (~/.agents/skills, cloudflare plugin), ' \
                            'review (~/.gemini/config/skills, cloudflare plugin)'
  end

  def test_an_excluded_broken_link_is_still_reported
    broken_link('.agents/skills/cloudflare')
    settings({ 'path' => '~/.agents/skills', 'exclude' => %w[cloudflare] })
    assert_includes report, '1 skill link(s) point nowhere: ~/.agents/skills/cloudflare'
  end

  def test_malformed_settings_without_an_agents_folder_are_reported
    skill('.gemini/config/skills/review')
    antigravity_plugin('pack', skills: %w[review])
    write('.gemini/config/skills.json', '{not json')
    text = report
    assert_includes text, 'Antigravity skill settings not read: ~/.gemini/config/skills.json is not valid JSON'
    assert_includes text, 'Antigravity loads 1 skill name(s) twice: review (~/.gemini/config/skills, pack plugin)'
  end

  private

  def link(target, relative)
    path = File.join(@home, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.symlink(File.join(@home, target), path)
  end

  def settings(*entries) = write('.gemini/config/skills.json', JSON.generate('entries' => entries))
end

# An unreadable or malformed skills.json excludes nothing and degrades the check.
class DoctorAntigravitySkillSettingsFaultsTest < Minitest::Test
  include CompanionSkillsSupport

  DUPLICATE = '[DEGRADED] Companion skills — Antigravity loads 1 skill name(s) twice: ' \
              'cloudflare (~/.agents/skills, cloudflare plugin)'
  NOT_READ = 'Antigravity skill settings not read: '
  SHAPES = {
    [] => '.gemini/config/skills.json is not a JSON object',
    { 'entries' => {} } => 'entries is not a list of objects',
    { 'entries' => [{ 'exclude' => ['cloudflare'] }] } => 'entries path is not a string',
    { 'entries' => [{ 'path' => "~/.agents/skills\u0000" }] } => 'string contains null byte',
    { 'entries' => [{ 'path' => '~/.agents/skills', 'exclude' => 'cloudflare' }] } =>
      'entries exclude is not a list of strings'
  }.freeze

  def setup
    super
    skill('.agents/skills/cloudflare')
    antigravity_plugin('cloudflare', skills: %w[cloudflare])
  end

  def test_invalid_json_is_reported_without_leaking_contents
    write('.gemini/config/skills.json', '{skills_secret_marker')
    text = report
    assert_includes text, "#{NOT_READ}~/.gemini/config/skills.json is not valid JSON"
    assert_includes text, DUPLICATE
    refute_includes text, 'skills_secret_marker'
  end

  def test_malformed_utf8_in_settings_preserves_duplicate_and_reports_error
    bad_list = "{\"entries\":[{\"path\":\"~/.agents/skills\",\"exclude\":[\"cloudflare\",\"\xFF\"]}]}"
    dup_keys = "{\"entries\":[{\"path\":\"~/.agents/skills\",\"exclude\":[\"\xFF\"],\"exclude\":[\"cloudflare\"]}]}"
    [bad_list, dup_keys].each do |raw|
      write_binary_settings(raw)
      text = report
      assert_includes text, "#{NOT_READ}~/.gemini/config/skills.json is not valid JSON"
      assert_includes text, DUPLICATE
    end
  end

  def test_installed_launcher_rejects_duplicate_key_malformed_utf8
    write_binary_settings(
      "{\"entries\":[{\"path\":\"~/.agents/skills\",\"exclude\":[\"\xFF\"],\"exclude\":[\"cloudflare\"]}]}"
    )
    env = SESSION_ENV_CLEARED.merge('HOME' => @home, 'SHAKA_CALL_LOG' => 'off', 'SHAKA_NOTICES' => 'off')
    output, _err, _status = Open3.capture3(env, *SHAKA_COMMAND, 'doctor', '--root', @home)
    assert_includes output, "#{NOT_READ}~/.gemini/config/skills.json is not valid JSON"
    assert_includes output, DUPLICATE
  end

  def test_unexpected_shapes_are_reported
    SHAPES.each do |data, message|
      write('.gemini/config/skills.json', JSON.generate(data))
      text = report
      assert_includes text, "#{NOT_READ}#{message}"
      assert_includes text, DUPLICATE
    end
  end

  def test_malformed_entry_for_another_folder_preserves_duplicate_and_reports_error
    write('.gemini/config/skills.json',
          JSON.generate('entries' => [
                          { 'path' => '~/.agents/skills', 'exclude' => %w[cloudflare] },
                          { 'path' => '~/elsewhere', 'exclude' => 'cloudflare' }
                        ]))
    text = report
    assert_includes text, "#{NOT_READ}entries exclude is not a list of strings"
    assert_includes text, DUPLICATE
  end

  def test_a_dangling_settings_link_is_reported
    broken_link('.gemini/config/skills.json')
    text = report
    assert_includes text, NOT_READ
    assert_includes text, DUPLICATE
  end

  def test_a_named_pipe_is_reported_without_blocking
    skip 'FIFO unsupported on this platform' unless File.respond_to?(:mkfifo)

    File.mkfifo(File.join(@home, '.gemini/config/skills.json'))
    text = report
    assert_includes text, "#{NOT_READ}~/.gemini/config/skills.json is not a regular file"
    assert_includes text, DUPLICATE
  rescue NotImplementedError
    skip 'FIFO unsupported on this platform'
  end

  def test_an_unreadable_settings_file_is_reported
    write('.gemini/config/skills.json', JSON.generate('entries' => []))
    @locked = File.join(@home, '.gemini/config/skills.json')
    File.chmod(0o000, @locked)
    skip 'this account reads unreadable files' if File.readable?(@locked)

    text = report
    assert_includes text, "#{NOT_READ}Permission denied"
    assert_includes text, DUPLICATE
  end

  private

  def write_binary_settings(bytes)
    path = File.join(@home, '.gemini/config/skills.json')
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, bytes)
  end
end
