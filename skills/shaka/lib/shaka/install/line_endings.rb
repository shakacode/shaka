# frozen_string_literal: true

require_relative '../executable_file'
require_relative 'refusal'

module Shaka
  module Install
    # Outside Windows a clone keeps the user's Git settings, so core.autocrlf=true would check the helper
    # launcher out with a carriage return it cannot start with. The installer refuses before Git writes files.
    module LineEndings
      STATE = 'Installation would check out Shaka with Windows line endings, and its helper could not start'

      private

      # writer names the command that writes the files: a branch :clone, a release's :checkout after its
      # --no-checkout clone, or an :update's merge.
      def refuse_line_ending_conversion(writer)
        return if ExecutableFile.windows?

        file, value = line_ending_setting(writer)
        return unless value == 'true'

        found = "core.autocrlf=true #{writer == :update ? "for #{@root}" : 'in your Git settings'}"
        found += " (#{file})" if file
        raise ArgumentError, Refusal.message(STATE, found, line_ending_step(writer, file))
      end

      # Read with that command's environment. Before a clone the empty destination is no repository, and the
      # ceiling keeps Git from reading a repository around it, so the read sees what the new clone inherits.
      def line_ending_setting(writer)
        env = writer == :update ? {} : { 'GIT_CEILING_DIRECTORIES' => File.dirname(@root) }
        output, _, status = run_git('config', '--show-origin', '-z', '--type=bool-or-str', '--get', 'core.autocrlf',
                                    like: writer == :clone ? 'clone' : 'config', env:)
        return unless status.success?

        origin, value = output.split("\0")
        file = origin.delete_prefix('file:') if origin.start_with?('file:')
        [file && File.expand_path(file, @root), value]
      end

      # The command changes the file whose value Git used, so a later file or include cannot keep it on. An
      # update changes only this checkout, unless the value already comes from the checkout's own files.
      def line_ending_step(writer, file)
        update = writer == :update
        "turn conversion on checkout off, then rerun #{update ? 'the update' : 'the installer'}: " \
          "#{Refusal.command(*line_ending_command(update, file), 'core.autocrlf', update ? 'false' : 'input')}"
      end

      def line_ending_command(update, file)
        if file && (!update || file.start_with?(File.join(@root, '.git', '')))
          ['git', 'config', '--file', file]
        elsif update
          ['git', '-C', @root, 'config']
        else
          %w[git config --global]
        end
      end
    end
  end
end
