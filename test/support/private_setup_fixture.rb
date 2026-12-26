# frozen_string_literal: true

require_relative '../test_helper'
require_relative 'private_source_fixture'
require_relative 'git_template_fixture'
require 'shaka/seam'

module PrivateSetupFixture
  include PrivateSourceFixture

  def with_setup
    template = GitTemplateFixture.fetch(:private_setup) { |dir| build_setup_repository(dir) }
    Dir.mktmpdir('shaka-private') do |dir|
      root = GitTemplateFixture.copy(template, File.join(dir, 'repo'))
      yield root, head(root)
    end
  end

  def build_setup_repository(root)
    initialize_private_repository(root)
    commit_project(root)
    FileUtils.mkdir_p(File.join(root, 'bin'))
    File.write(File.join(root, 'bin/probe'), "#!/bin/sh\nexit 0\n")
    File.chmod(0o755, File.join(root, 'bin/probe'))
    commit_file(root, 'bin/probe', 'add probe')
  end

  def options
    { setup_command: 'bin/probe', validate_command: 'bin/probe', test_command: 'bin/probe',
      review_policy: 'none' }
  end

  def setup_private(root, ref) = Shaka::Seam::PrivateSetup.new(root:, ref:, options: options).setup
  def recovery(root) = Shaka::Seam::PrivateRecovery.new(root:)
  def config_path(root) = File.join(root, '.agents/shaka/config.yml')
  def copy_path(result) = File.join(result.fetch('recovery'), 'current/config.yml')

  def note_private_config(root, note)
    File.open(config_path(root), 'a') { |file| file.puts "# #{note}" }
  end

  def cli_setup_args(root, ref)
    ['private', 'setup', '--root', root, '--ref', ref,
     '--setup-command', 'bin/probe', '--validate-command', 'bin/probe',
     '--test-command', 'bin/probe', '--review-policy', 'none']
  end
end
