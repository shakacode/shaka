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

      private

      # like names the command whose environment the checkout or merge that follows uses.
      def refuse_line_ending_conversion(action, like: nil)
        return if ExecutableFile.windows?

        file, value = line_ending_setting(like)
        return unless value == 'true'

        # The destination was empty before this clone, so removing its .git leaves it ready for a rerun.
        FileUtils.rm_rf(File.join(@root, '.git')) if action == :install
        found = "core.autocrlf=true for #{@root}#{" in #{file}" if file}"
        raise ArgumentError, Refusal.message(STATE, found, line_ending_step(action, file))
      end

      def line_ending_setting(like)
        output, _, status = run_git('config', '--show-origin', '-z', '--type=bool-or-str', '--get', 'core.autocrlf',
                                    like:)
        return unless status.success?

        origin, value = output.split("\0")
        file = origin.delete_prefix('file:') if origin.start_with?('file:')
        [file && File.expand_path(file, @root), value]
      end

      # Name the file Git read the value from: a command aimed at another file can lose to it. A new
      # repository's own config came from the Git template, which outranks every user file.
      def line_ending_step(action, file)
        rerun = action == :update ? 'the update' : 'the installer'
        if action == :install && file&.start_with?(File.join(@root, '.git', ''))
          "remove core.autocrlf from your Git template (#{TEMPLATE}), then rerun #{rerun}"
        else
          "set core.autocrlf to input or false in #{file || 'your Git settings'}, then rerun #{rerun}"
        end
      end
    end
  end
end
