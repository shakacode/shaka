# frozen_string_literal: true

require_relative 'official_install_support'

# Throwaway diagnosis for issue 1637: prints what the update's revision check sees. Never merged.
class WindowsUpdateDiagnosticTest < Minitest::Test
  include OfficialInstallSupport

  KEYS = %w[core.autocrlf core.eol].freeze
  AGENTS = %w[--agent antigravity --agent codex].freeze

  def test_a_fixture_checkout_as_is
    show_config('A')
    report('A install', invoke('--directory', @root, '--repository', @remote, *AGENTS))
    publish
    report('A update', invoke('--update'))
  end

  def test_b_fixture_checkout_with_clone_settings
    git('-C', @root, 'config', 'core.autocrlf', 'false')
    git('-C', @root, 'config', 'core.eol', 'lf')
    show_config('B')
    report('B install', invoke('--directory', @root, '--repository', @remote, *AGENTS))
    publish
    report('B update', invoke('--update'))
  end

  def test_c_installer_clone_under_converting_home
    FileUtils.mkdir_p(@home)
    File.write(File.join(@home, '.gitconfig'), "[core]\n\tautocrlf = true\n")
    show_config('C')
    report('C install', invoke('--repository', @remote, *AGENTS))
    publish
    report('C update', invoke('--update'))
    show_clone(File.join(@home, '.local/share/shaka/source'))
  end

  private

  def show_clone(clone)
    file = File.join(clone, 'skills/shaka/lib/shaka/installer.rb')
    puts "DIAG C installer.rb has CR: #{File.file?(file) ? File.binread(file).include?("\r") : 'missing'}"
    settings, = Open3.capture2e('git', '-C', clone, 'config', '--local', '--list')
    puts "DIAG C clone local config: #{settings.inspect}"
  end

  def publish
    File.write(File.join(@source, 'SKILL.md'), 'updated skill')
    commit_source
    git('-C', @root, 'push', '-q', 'origin', 'main')
  end

  def report(label, (output, status))
    puts "DIAG #{label} success=#{status.success?}", output.lines.map { |line| "    #{line}" }.join
  end

  def show_config(label)
    FileUtils.mkdir_p(@home)
    puts "DIAG #{label} #{Open3.capture2e('git', '--version').first.strip}"
    { 'installer home' => { 'HOME' => @home }, 'test process' => {} }.each do |name, env|
      KEYS.each do |key|
        output, = Open3.capture2e(env, 'git', '-C', @root, 'config', '--show-origin', '--show-scope', '--get-all', key)
        puts "DIAG #{label} #{name} #{key}: #{output.strip.inspect}"
      end
    end
  end
end
