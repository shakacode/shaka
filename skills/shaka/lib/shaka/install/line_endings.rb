# frozen_string_literal: true

require 'fileutils'
require_relative '../executable_file'
require_relative 'refusal'

module Shaka
  module Install
    # Outside Windows a clone keeps the user's Git settings, so core.autocrlf=true would check the helper
    # launcher out with a carriage return it cannot start with. An install clones without checking out and
    # reads the setting inside the new repository, where conditional includes apply as they will for the
    # checkout; an update reads its checkout's before merging.
    module LineEndings
      STATE = 'Installation would check out Shaka with Windows line endings, and its helper could not start'
      TEMPLATE = 'git config --get init.templateDir names its directory'
      Setting = Struct.new(:scope, :file, :value)

      private

      # like names the command whose environment the checkout or merge that follows uses.
      def refuse_line_ending_conversion(action, like: nil)
        return if ExecutableFile.windows?

        setting = line_ending_setting(like)
        return unless setting&.value == 'true'

        # The destination was empty before this clone, so removing its .git leaves it ready for a rerun.
        FileUtils.rm_rf(File.join(@root, '.git')) if action == :install
        found = "core.autocrlf=true for #{@root}#{" in #{setting.file}" if setting.file}"
        raise ArgumentError, Refusal.message(STATE, found, line_ending_step(action, setting, like))
      end

      def line_ending_setting(like)
        output, _, status = run_git('config', '--show-scope', '--show-origin', '-z', '--type=bool-or-str', '--get',
                                    'core.autocrlf', like:)
        return unless status.success?

        scope, origin, value = output.split("\0")
        file = origin.delete_prefix('file:') if origin.start_with?('file:')
        Setting.new(scope, file && File.expand_path(file, @root), value)
      end

      # A printed command must win over the value Git read. An install's --global write outranks every system
      # file and replaces the value in the account's own file; an update's --local write outranks the account
      # and the system. Otherwise the step names the file, because a write elsewhere could lose to it.
      def line_ending_step(action, setting, like)
        rerun = action == :update ? 'the update' : 'the installer'
        return "remove core.autocrlf from your Git template (#{TEMPLATE}), then rerun #{rerun}" if
          action == :install && %w[local worktree].include?(setting.scope)

        command = line_ending_command(action, setting, like)
        return "turn conversion on checkout off, then rerun #{rerun}: #{Refusal.command(*command)}" if command

        "set core.autocrlf to input or false in #{setting.file || 'your Git settings'}, then rerun #{rerun}"
      end

      def line_ending_command(action, setting, like)
        if action == :update
          ['git', '-C', @root, 'config', '--local', '--replace-all', 'core.autocrlf', 'false'] if
            %w[global system].include?(setting.scope)
        elsif setting.scope == 'system' || account_file?(setting.file, like)
          %w[git config --global --replace-all core.autocrlf input]
        end
      end

      # A --global write in the person's shell goes to GIT_CONFIG_GLOBAL, which only a branch clone's read honors.
      def account_file?(file, like)
        global = ENV.fetch('GIT_CONFIG_GLOBAL', nil)
        return false if global && like != 'clone'

        files = [global, File.expand_path('~/.gitconfig'),
                 File.join(ENV.fetch('XDG_CONFIG_HOME', File.expand_path('~/.config')), 'git/config')]
        file && files.compact.any? { |candidate| File.exist?(candidate) && File.identical?(file, candidate) }
      end
    end
  end
end
