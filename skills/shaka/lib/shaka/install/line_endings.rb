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
      # A new repository's own config comes from the Git template, and it outranks every other file.
      TEMPLATE_STEP = 'remove core.autocrlf from the config file in your Git template directory ' \
                      '(git config --get init.templateDir names it), then rerun the installer'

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

      # --replace-all clears every entry in the file that won, and an explicit file or scope keeps GIT_CONFIG
      # from redirecting the write. An update changes only this checkout.
      def line_ending_step(action, file)
        update = action == :update
        return TEMPLATE_STEP if !update && file&.start_with?(File.join(@root, '.git', ''))

        "turn conversion on checkout off, then rerun #{update ? 'the update' : 'the installer'}: " \
          "#{Refusal.command(*line_ending_command(update, file), '--replace-all', 'core.autocrlf',
                             update ? 'false' : 'input')}"
      end

      def line_ending_command(update, file)
        if file && (update ? file.start_with?(File.join(@root, '.git', '')) : File.writable?(file))
          ['git', 'config', '--file', file]
        elsif update
          ['git', '-C', @root, 'config', '--local']
        else
          %w[git config --global]
        end
      end
    end
  end
end
