# frozen_string_literal: true

require_relative 'official_install_support'
require 'yaml'

class InstallAntigravityTowersTest < Minitest::Test
  include OfficialInstallSupport

  TOWERS = %w[mct-antigravity rct-antigravity].freeze

  def setup
    super
    copy_tower_fixture
    commit_source
    git('-C', @root, 'push', '-q', 'origin', 'main')
  end

  def test_antigravity_towers_install_discover_and_update
    installed, skills = install_antigravity_towers
    TOWERS.each { |name| assert_discoverable_skill(skills, name) }
    assert_installed_launcher_runs(skills) unless Gem.win_platform?
    update_towers
    output, status = invoke('--directory', installed, '--update')
    assert_predicate status, :success?, output
    TOWERS.each { |name| assert_includes File.read(File.join(skills, name, 'SKILL.md')), 'Updated fixture.' }
    assert_predicate invoke('--directory', installed, '--verify').last, :success?
  end

  def test_antigravity_towers_verify_and_repair_missing_link
    installed, skills = install_antigravity_towers
    File.unlink(File.join(skills, 'rct-antigravity'))
    refute_predicate invoke('--directory', installed, '--verify').last, :success?
    output, status = Open3.capture2e({ 'HOME' => @home }, RbConfig.ruby,
                                     File.join(installed, 'bin/install'), '--repair')
    assert_predicate status, :success?, output
    assert File.symlink?(File.join(skills, 'rct-antigravity'))
  end

  def test_reinstalling_preserves_antigravity_towers_and_rejects_flag_during_maintenance
    official_install
    assert_predicate invoke('--with-antigravity-towers').last, :success?
    assert_predicate invoke.last, :success?
    (%w[shaka] + TOWERS).each { |name| assert File.symlink?(File.join(@skills_dir, name)), name }
    %w[--update --verify].each do |action|
      output, status = invoke(action, '--with-antigravity-towers')
      refute_predicate status, :success?
      assert_includes output, 'Use bin/install to change installation selections'
    end
  end

  def test_refused_settings_location_preserves_antigravity_towers_flag_in_guidance
    bad = File.join(@home, '.agents/shaka')
    output, status = invoke('--directory', bad, '--agent', 'antigravity', '--with-antigravity-towers',
                            '--no-session-hook')
    refute_predicate status, :success?
    assert_includes output, 'Installation checkout is under'
    assert_includes output, '--with-antigravity-towers'
  end

  private

  def copy_tower_fixture
    TOWERS.each { |name| FileUtils.cp_r(repo_path("skills/#{name}"), File.join(@root, 'skills', name)) }
    launcher = File.join(@root, 'skills/shaka/scripts/antigravity-towers')
    FileUtils.cp(repo_path('skills/shaka/scripts/antigravity-towers'), launcher)
    File.chmod(0o755, launcher)
    copy_tower_library
  end

  def copy_tower_library
    hosts = File.join(@root, 'skills/shaka/lib/shaka/hosts')
    FileUtils.mkdir_p(hosts)
    %w[antigravity_towers.rb antigravity_towers].each do |entry|
      FileUtils.cp_r(repo_path("skills/shaka/lib/shaka/hosts/#{entry}"), hosts)
    end
  end

  def repo_path(relative) = File.expand_path("../#{relative}", __dir__)

  def install_antigravity_towers
    installed = File.join(@directory, 'installation')
    output, status = invoke('--directory', installed, '--repository', @remote,
                            '--agent', 'antigravity', '--with-antigravity-towers')
    assert_predicate status, :success?, output
    skills = File.join(@home, '.agents/skills')
    assert_equal %w[mct-antigravity rct-antigravity shaka],
                 Dir.children(skills).reject { |name| name.start_with?('.') }.sort
    [installed, skills]
  end

  def update_towers
    TOWERS.each do |name|
      File.open(File.join(@root, 'skills', name, 'SKILL.md'), 'a') { |file| file.puts 'Updated fixture.' }
    end
    commit_source
    git('-C', @root, 'push', '-q', 'origin', 'main')
  end

  def assert_installed_launcher_runs(skills)
    out, _err, status = Open3.capture3({ 'HOME' => @home, 'ANTIGRAVITY_LS_ADDRESS' => nil },
                                       File.join(skills, 'shaka/scripts/antigravity-towers'), 'get')
    refute_predicate status, :success?
    assert_equal({ 'status' => 'error', 'reason' => 'missing_env' }, JSON.parse(out))
  end

  def assert_discoverable_skill(skills, name)
    path = File.join(skills, name, 'SKILL.md')
    assert File.symlink?(File.join(skills, name)), name
    metadata = YAML.safe_load(File.read(path).split('---', 3)[1])
    assert_equal name, metadata.fetch('name')
    refute_empty metadata.fetch('description')
  end
end
