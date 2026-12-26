# frozen_string_literal: true

require_relative '../configuration_layout_fixture'
require 'shaka/configuration'

# A repository with private Shaka settings, for every test file that reads them.
module PrivateSourceFixture
  include ConfigurationLayoutFixture

  def with_git_repository
    Dir.mktmpdir('shaka-private') do |root|
      initialize_private_repository(root)
      yield root
    end
  end

  def initialize_private_repository(root)
    git(root, 'init', '--quiet')
    git(root, 'config', 'user.name', 'Test')
    git(root, 'config', 'user.email', 'test@example.com')
  end

  def git(root, *)
    system(GIT_ENV_CLEARED, 'git', '-C', root, *, exception: true)
  end

  def with_private_repository
    with_git_repository do |root|
      ref = commit_project(root)
      write_private_seam(root)
      yield root, ref
    end
  end

  def commit_project(root)
    File.write(File.join(root, 'README.md'), "project\n")
    git(root, 'add', 'README.md')
    git(root, 'commit', '--quiet', '-m', 'project')
    head(root)
  end

  def head(root)
    Open3.capture2(GIT_ENV_CLEARED, 'git', '-C', root, 'rev-parse', 'HEAD').first.strip
  end

  def write_private_seam(root)
    FileUtils.mkdir_p(File.join(root, '.agents/shaka/bin'))
    create_new_commands(root)
    File.write(File.join(root, '.agents/shaka/config.yml'), YAML.dump(config))
  end

  def report(root, ref)
    Shaka::Configuration.private_source(root:, ref:)
  end

  def add_optional(root, name)
    path = File.join(root, '.agents/shaka/bin', name)
    File.write(path, "#!/bin/sh\n")
    File.chmod(0o755, path)
  end

  def write_review_prompt_policy(root)
    policy = config.merge('review' => review_policy('replacement_prompt_file' => 'review.md'))
    File.write(File.join(root, '.agents/shaka/config.yml'), YAML.dump(policy))
  end

  def commit_file(root, path, message)
    git(root, 'add', path)
    git(root, 'commit', '--quiet', '-m', message)
  end

  def with_inaccessible_agents(root)
    agents = File.join(File.realpath(root), '.agents')
    lstat = File.method(:lstat)
    File.define_singleton_method(:lstat) do |path|
      raise Errno::EACCES, path if path == agents

      lstat.call(path)
    end
    yield
  ensure
    File.define_singleton_method(:lstat, lstat) if lstat
  end

  def with_unreadable_config(root)
    path = File.join(File.realpath(root), '.agents/shaka/config.yml')
    read = File.method(:read)
    File.define_singleton_method(:read) do |requested, **options|
      raise Errno::EACCES, requested if requested == path

      read.call(requested, **options)
    end
    yield
  ensure
    File.define_singleton_method(:read, read) if read
  end
end
