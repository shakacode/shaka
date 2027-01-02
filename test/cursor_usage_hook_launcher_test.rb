# frozen_string_literal: true

require_relative 'install_support'
require 'json'

module CursorUsageHookLauncherSupport
  SOURCE_HOOK = File.expand_path('../skills/shaka/scripts/cursor-usage-hook', __dir__)
  SESSION = '11111111-1111-4111-8111-111111111111'
  GENERATION = '00000000-0000-4000-8000-000000000002'
  PAYLOAD = JSON.generate(
    conversation_id: SESSION, generation_id: GENERATION, hook_event_name: 'stop',
    model: 'cursor-grok-4.6-medium', model_id: 'grok-4.6', input_tokens: 100, output_tokens: 20
  ).freeze

  private

  def run_hook(hook, env, stdin_data: PAYLOAD, chdir: nil)
    options = { stdin_data: }
    options[:chdir] = chdir if chdir
    Open3.capture2e(env, [hook, hook], **options)
  end

  def old_system_ruby_version
    return unless File.executable?('/usr/bin/ruby')

    version, status = Open3.capture2('/usr/bin/ruby', '-e', 'print RUBY_VERSION')
    version if status.success? && (version.split('.').map(&:to_i) <=> [3, 4]).negative?
  end

  def install_full_skill
    replace_fixture_with_full_skill
    output, status = run_installer('--skills-dir', @skills_dir)
    assert_predicate status, :success?, output
  end

  def dedicated_checkout_with_cursor_home
    root = File.join(@directory, 'dedicated')
    populate_dedicated_checkout(root)
    cursor_home = File.join(@directory, 'cursor')
    link = File.join(cursor_home, 'skills/shaka')
    FileUtils.mkdir_p(File.dirname(link))
    File.symlink(File.join(root, 'skills/shaka'), link)
    [root, cursor_home]
  end

  def populate_dedicated_checkout(root)
    FileUtils.mkdir_p([File.join(root, '.git'), File.join(root, 'skills')])
    FileUtils.cp_r(File.expand_path('../skills/shaka', __dir__), File.join(root, 'skills/shaka'))
    File.write(File.join(root, '.git/shaka-install.json'), "{}\n")
    File.write(File.join(root, '.git/shaka-ruby'), "#{File.realpath(RbConfig.ruby)}\n")
  end

  def hostile_environment
    bin = File.dirname(fake_ruby('ruby', 'echo "project ruby ran" >&2; exit 1'))
    poison = File.join(@directory, 'poison-rubylib')
    FileUtils.mkdir_p(poison)
    File.write(File.join(poison, 'json.rb'), "abort 'project RUBYLIB leaked'\n")
    { 'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'SHAKA_RUBY' => nil,
      'RUBYOPT' => '-rmissing_project_bundler', 'RUBYLIB' => poison }
  end

  def fake_ruby(name, body)
    path = File.join(@directory, 'fake-bin', name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, path)
    path
  end
end

# Cursor's stop hook must select Shaka's own Ruby and stop cleanly on older Rubies.
class CursorUsageHookRubyCheckTest < Minitest::Test
  HOOK_RB = File.expand_path('../skills/shaka/scripts/cursor_usage_hook.rb', __dir__)
  OLD_RUBY = 'Object.send(:remove_const, :RUBY_VERSION); RUBY_VERSION = "2.6.10"; load ARGV.shift'

  def test_entry_point_reports_ruby_requirement_instead_of_syntax_error_on_old_ruby
    output, status = Open3.capture2e(RbConfig.ruby, '-W0', '-e', OLD_RUBY, HOOK_RB)
    refute_predicate status, :success?, output
    assert_includes output, 'Shaka needs Ruby 3.4 or newer; this Ruby is 2.6.10.'
    refute_includes output, 'SyntaxError'
  end
end

# Exercises the Unix sh launcher across installed layouts, SHAKA_RUBY, and hostile PATHs.
class CursorUsageHookLauncherTest < Minitest::Test
  include InstallTestSupport
  include CursorUsageHookLauncherSupport

  def setup = WINDOWS ? skip('Windows cannot start the sh launcher directly') : super
  def teardown = (super if @directory)

  def test_installed_hook_uses_recorded_ruby_and_ignores_project_ruby_and_rubylib
    install_full_skill
    usage = File.join(@directory, 'usage')
    output, status = run_hook(File.join(@destination, 'scripts/cursor-usage-hook'),
                              hostile_environment.merge('CURSOR_USAGE_DIR' => usage))
    assert_predicate status, :success?, output
    assert_equal GENERATION, JSON.parse(File.read(File.join(usage, "#{SESSION}.jsonl")))['generation_id']
  end

  def test_shaka_ruby_overrides_recorded_ruby
    install_full_skill
    override = fake_ruby('override-ruby', 'echo "override $*"')
    output, status = run_hook(File.join(@destination, 'scripts/cursor-usage-hook'),
                              { 'SHAKA_RUBY' => override }, stdin_data: '')
    assert_predicate status, :success?, output
    preload = '-r /.+/lib/shaka/ruby_requirement\.rb'
    assert_match(%r{\Aoverride --disable-gems --disable-rubyopt #{preload} /.+/scripts/cursor_usage_hook\.rb$}, output)
  end

  def test_installed_package_hook_refuses_fallback_when_recorded_ruby_is_missing
    install_full_skill
    File.unlink(File.join(@home, '.local/share/shaka/installs/.shaka-ruby'))
    output, status = run_hook(File.join(@destination, 'scripts/cursor-usage-hook'), hostile_environment, stdin_data: '')
    refute_predicate status, :success?
    assert_includes output, 'Rerun bin/install with Ruby 3.4'
    refute_includes output, 'project ruby ran'
  end

  def test_dedicated_checkout_hook_works_from_cursor_home_under_minimal_system_path
    _root, cursor_home = dedicated_checkout_with_cursor_home
    usage = File.join(@directory, 'usage')
    env = { 'PATH' => '/usr/bin:/bin', 'SHAKA_RUBY' => nil, 'CURSOR_USAGE_DIR' => usage }
    output, status = run_hook('skills/shaka/scripts/cursor-usage-hook', env, chdir: cursor_home)
    assert_predicate status, :success?, output
    assert_equal GENERATION, JSON.parse(File.read(File.join(usage, "#{SESSION}.jsonl")))['generation_id']
  end

  def test_dedicated_checkout_hook_refuses_missing_ruby_record
    root, cursor_home = dedicated_checkout_with_cursor_home
    File.unlink(File.join(root, '.git/shaka-ruby'))
    output, status = run_hook('skills/shaka/scripts/cursor-usage-hook', hostile_environment,
                              stdin_data: '', chdir: cursor_home)
    refute_predicate status, :success?
    assert_includes output, "Found: no Ruby, recorded in #{File.realpath(root)}/.git/shaka-ruby"
    refute_includes output, 'project ruby ran'
  end

  def test_system_ruby_below_3_4_stops_cleanly_without_syntax_error
    version = old_system_ruby_version
    skip 'system /usr/bin/ruby below 3.4 is not present' unless version

    output, status = run_hook(SOURCE_HOOK, { 'PATH' => '/usr/bin:/bin', 'SHAKA_RUBY' => nil })
    refute_predicate status, :success?, output
    assert_includes output, "Shaka needs Ruby 3.4 or newer; this Ruby is #{version}."
    refute_includes output, 'SyntaxError'
  end
end
