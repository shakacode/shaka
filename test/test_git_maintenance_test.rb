# frozen_string_literal: true

require_relative 'test_helper'

# Hosted validate failed when Git's background maintenance removed .git/objects/maintenance.lock
# while Dir.mktmpdir was deleting a fixture repository.
class TestGitMaintenanceTest < Minitest::Test
  def test_fixture_repositories_never_start_background_maintenance
    Dir.mktmpdir('shaka-maintenance') do |root|
      output, status = Open3.capture2e(TEST_GIT, 'init', '--quiet', root)
      assert_predicate status, :success?, output

      assert_equal(%w[false 0], %w[maintenance.auto gc.auto].map { |key| config(root, key) })
    end
  end

  def test_an_explicit_global_config_is_kept_alone
    assert_equal ['/explicit'], TestGitConfig.own_files('GIT_CONFIG_GLOBAL' => '/explicit', 'HOME' => '/home')
  end

  # Git reads the XDG file first, so ~/.gitconfig wins a conflict.
  def test_default_files_keep_gits_order
    assert_equal %w[~/.config/git/config ~/.gitconfig], TestGitConfig.own_files({})
    assert_equal %w[/xdg/git/config ~/.gitconfig], TestGitConfig.own_files('XDG_CONFIG_HOME' => '/xdg')
  end

  # Install tests point HOME at a temporary directory; that home's config must still apply.
  def test_a_changed_home_still_supplies_its_own_config
    Dir.mktmpdir('shaka-home') do |home|
      File.write(File.join(home, '.gitconfig'), "[user]\n\tname = Fake Home\n")
      File.write(File.join(home, 'config'), TestGitConfig.text({}))
      env = { 'HOME' => home, 'XDG_CONFIG_HOME' => nil, 'GIT_CONFIG_GLOBAL' => File.join(home, 'config') }
      output, = Open3.capture2e(env, TEST_GIT, '-C', home, 'config', '--get', 'user.name')

      assert_equal 'Fake Home', output.strip
    end
  end

  def test_a_developer_setting_survives_and_maintenance_still_wins
    Dir.mktmpdir('shaka-own-config') do |dir|
      own = File.join(dir, 'own')
      File.write(own, "[user]\n\tname = Developer\n[gc]\n\tauto = 50\n")
      File.write(File.join(dir, 'config'), TestGitConfig.text('GIT_CONFIG_GLOBAL' => own))

      assert_equal(%w[Developer 0], %w[user.name gc.auto].map { |key| config(dir, key, File.join(dir, 'config')) })
    end
  end

  def test_a_path_with_comment_characters_is_still_included
    Dir.mktmpdir('shaka-#own;config') do |dir|
      own = File.join(dir, 'own "config"')
      File.write(own, "[user]\n\tname = Developer\n")
      File.write(File.join(dir, 'config'), TestGitConfig.text('GIT_CONFIG_GLOBAL' => own))

      assert_equal 'Developer', config(dir, 'user.name', File.join(dir, 'config'))
    end
  end

  def config(root, key, global = ENV.fetch('GIT_CONFIG_GLOBAL'))
    output, = Open3.capture2e({ 'GIT_CONFIG_GLOBAL' => global }, TEST_GIT, '-C', root, 'config', '--get', key)
    output.strip
  end
end

class TestHomeIsolationTest < Minitest::Test
  PROBE = <<~RUBY
    require_relative 'test/test_helper'
    require 'shaka/configuration/machine_reviewers'
    reviewers = Shaka::Configuration::MachineReviewers.load(home: Dir.home)
    puts "reviewers=\#{reviewers.inspect}"
    puts "bundle_user_home=\#{ENV.fetch('BUNDLE_USER_HOME')}"
    %w[user.name user.email gc.auto maintenance.auto].each do |key|
      value, = Open3.capture2e(TEST_GIT, 'config', '--get', key)
      puts "\#{key}=\#{value.strip}"
    end
    output, status = Open3.capture2e('bundle', 'config', 'get', 'path')
    abort("bundle config failed: \#{output}") unless status.success?
    puts output
  RUBY

  def test_test_helper_isolates_home_and_preserves_bundler_user_config
    Dir.mktmpdir('shaka-fake-developer-home') do |dev_home|
      write_developer_home_fixtures(dev_home)
      [nil, ''].each { |bundle_home| assert_isolated_probe(dev_home, bundle_home, File.join(dev_home, '.bundle')) }
      custom = write_custom_bundle_config(dev_home)
      assert_isolated_probe(dev_home, custom, custom, expected_path: 'vendor/custom-bundle')
    end
  end

  private

  def assert_isolated_probe(dev_home, bundle_home, expected_bundle_home, expected_path: 'vendor/isolated-test')
    output, status = run_isolated_helper_probe(dev_home, bundle_home)

    assert_predicate status, :success?, output
    assert_probe_lines(output, expected_bundle_home, expected_path)
  end

  def assert_probe_lines(output, expected_bundle_home, expected_path)
    ['reviewers=nil', "bundle_user_home=#{expected_bundle_home}", expected_path,
     'user.name=Developer Git', 'user.email=dev@example.test',
     'gc.auto=0', 'maintenance.auto=false'].each { |line| assert_includes output, line }
  end

  def write_developer_home_fixtures(home)
    write_fixture_file(home, '.agents/shaka/local-reviewers.yml',
                       "version: 1\nreviewers:\n  - provider: xai\n    model_family: grok\n")
    write_fixture_file(home, '.bundle/config', "---\nBUNDLE_PATH: \"vendor/isolated-test\"\n")
    write_fixture_file(home, '.config/git/config', "[user]\n\tname = XDG Git\n\temail = dev@example.test\n")
    write_fixture_file(home, '.gitconfig', "[user]\n\tname = Developer Git\n[gc]\n\tauto = 50\n")
  end

  def write_custom_bundle_config(home)
    custom = File.join(home, 'custom-bundle')
    write_fixture_file(custom, 'config', "---\nBUNDLE_PATH: \"vendor/custom-bundle\"\n")
    custom
  end

  def write_fixture_file(root, relative, content)
    path = File.join(root, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  def run_isolated_helper_probe(dev_home, bundle_home)
    env = { 'HOME' => dev_home, 'BUNDLE_USER_HOME' => bundle_home, 'BUNDLE_IGNORE_CONFIG' => nil,
            'BUNDLE_USER_CONFIG' => nil, 'BUNDLE_PATH' => nil, 'GIT_CONFIG_GLOBAL' => nil,
            'XDG_CONFIG_HOME' => nil, 'BUNDLE_APP_CONFIG' => File.join(dev_home, 'no-app-bundle') }
    env['USERPROFILE'] = dev_home if WINDOWS
    Open3.capture2e(env, RbConfig.ruby, '-e', PROBE, chdir: File.expand_path('..', __dir__))
  end
end
