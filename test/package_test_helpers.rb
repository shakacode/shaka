# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'support/git_template_fixture'
require 'fileutils'
require 'json'
require 'rbconfig'
require 'yaml'
require 'bundler'
require 'rubygems/package'

module PackageTestHelpers
  ROOT = File.expand_path('..', __dir__)

  def setup
    @directory = Dir.mktmpdir('workflows-package')
    @home = File.join(@directory, 'gem home')
    @environment = { 'GEM_HOME' => @home, 'GEM_PATH' => @home, 'HOME' => File.join(@directory, 'home') }
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def assert_packaged_links(root)
    Dir.glob(File.join(root, '**/*.md')).each do |path|
      relative_markdown_targets(path).each do |target|
        resolved = File.expand_path(target, File.dirname(path))
        assert resolved.start_with?("#{root}/") && File.exist?(resolved), "#{path}: missing #{target}"
      end
    end
  end

  def relative_markdown_targets(path)
    text = File.read(path).gsub(/```.*?```/m, '')
    text.scan(/\]\(([^)\s]+)\)/).flatten.filter_map do |target|
      target = target.delete_prefix('<').delete_suffix('>').split('#', 2).first
      next if target.nil? || target.empty? || target.match?(%r{\A(?:[a-z][\w+.-]*:|/)})

      target
    end
  end

  private

  # Build once per worker. Each test gets its own archive, gem home and installation.
  def gem_archive = @gem_archive ||= copy_gem_archive

  def copy_gem_archive
    template = GitTemplateFixture.fetch(:shaka_gem) do |dir|
      run_gem('build', 'shaka.gemspec', '--output', File.join(dir, 'shaka.gem'), chdir: ROOT)
    end
    GitTemplateFixture.copy(File.join(template, 'shaka.gem'), File.join(@directory, 'consumer.gem'))
  end

  def install_gem
    run_gem('install', '--local', '--no-document', gem_archive)
  end

  def with_consumer_seam
    Dir.mktmpdir('shaka-consumer-seam') do |root|
      FileUtils.mkdir_p(File.join(root, '.agents/shaka/bin'))
      %w[setup validate test].each do |name|
        path = File.join(root, '.agents/shaka/bin', name)
        File.write(path, "#!/bin/sh\nexit 0\n")
        File.chmod(0o755, path)
      end
      write_consumer_yaml(root, consumer_seam)
      yield root
    end
  end

  def write_consumer_yaml(root, data)
    File.write(File.join(root, '.agents/shaka/config.yml'), YAML.dump(data))
  end

  def consumer_seam
    {
      'version' => 1,
      'review' => { 'required' => 'none' },
      'merge' => { 'preference' => 'ask' }
    }
  end

  def capture_installed(*)
    Bundler.with_unbundled_env do
      Open3.capture3(@environment, File.join(@home, 'bin', 'shaka'), *)
    end
  end

  def run_gem(*, chdir: @directory)
    run_command('-S', 'gem', *, chdir: chdir)
  end

  def run_command(*, chdir: @directory)
    output, status = Bundler.with_unbundled_env do
      Open3.capture2e(@environment, RbConfig.ruby, *, chdir: chdir)
    end
    assert_predicate status, :success?, output
    output
  end
end
