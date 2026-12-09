# frozen_string_literal: true

module Shaka
  # Repository-facing names belong here; packaged workflow data is separate.
  module Configuration
    # Literal names for repository and machine configuration entry points.
    module Paths
      DIRECTORY = '.agents'
      POINTER = '.agents/shaka.md'
      CONTRACT = '.agents/shaka/config.yml'
      CONTRACT_STAGING_PREFIX = '.shaka-contract-migration-'
      PRIVATE_EXCLUDE_PATTERN = '/.agents/shaka/'
      COMMAND_DIRECTORY = '.agents/shaka/bin'
      REPOSITORY_ALLOWLIST = '.agents/shaka/trusted-github-actors.yml'
      GITLAB_REPOSITORY_ALLOWLIST = '.agents/shaka/trusted-gitlab-actors.yml'
      MACHINE_ALLOWLIST = '~/.agents/trusted-github-actors.yml'
      MACHINE_REVIEWERS = '.agents/shaka/local-reviewers.yml' # Relative to the home directory.
      # Test suites set this to the developer's HOME so a host local-reviewers.yml does not leak
      # into tests inheriting HOME, while fixture-HOME tests still load their file.
      MACHINE_REVIEWERS_IGNORE_HOME = 'SHAKA_IGNORE_MACHINE_REVIEWERS_HOME'
      PACKS = '.agents/shaka/packs' # Companion pack files, under the repository root.
      PERSONAL_SETTINGS = '.agents/shaka/config.yml' # Relative to the home directory.

      REQUIRED_COMMANDS = {
        'setup' => '.agents/shaka/bin/setup',
        'validate' => '.agents/shaka/bin/validate',
        'test' => '.agents/shaka/bin/test'
      }.freeze
      OPTIONAL_COMMANDS = {
        'validate_local' => '.agents/shaka/bin/validate-local',
        'trigger_hosted_ci' => '.agents/shaka/bin/trigger-hosted-ci'
      }.freeze
      COMMANDS = REQUIRED_COMMANDS.merge(OPTIONAL_COMMANDS).freeze
      REPOSITORY_NAMES = {
        DIRECTORY: DIRECTORY, COMMAND_DIRECTORY: COMMAND_DIRECTORY, CONTRACT: CONTRACT,
        POINTER: POINTER, REPOSITORY_ALLOWLIST: REPOSITORY_ALLOWLIST
      }.freeze
      GENERATED_FILES = [CONTRACT, POINTER, *COMMANDS.values].freeze

      def self.at(root, relative) = File.join(root, relative)

      # An interrupted contract write can leave an owned staging directory beside the contract.
      def self.private_tree_children(tree)
        Dir.children(tree).reject do |name|
          path = File.join(tree, name)
          name.start_with?(CONTRACT_STAGING_PREFIX) && File.directory?(path) && !File.symlink?(path)
        end
      end

      def self.ignored_machine_reviewers_home?(home)
        ignored = ENV.fetch(MACHINE_REVIEWERS_IGNORE_HOME, '')
        !ignored.empty? && resolve_directory(home) == resolve_directory(ignored)
      end

      def self.resolve_directory(path)
        File.realpath(path)
      rescue SystemCallError
        File.expand_path(path)
      end
      private_class_method :resolve_directory
    end
  end
end
