# frozen_string_literal: true

require_relative '../executable_file'
require_relative 'refusal'

module Shaka
  module Install
    # Outside Windows a clone keeps the user's Git settings, so core.autocrlf=true would check the helper
    # launcher out with a carriage return it cannot start with. Refusing first leaves no half-made checkout.
    module LineEndings
      STATE = 'Installation would check out Shaka with Windows line endings, and its helper could not start'

      private

      def refuse_line_ending_conversion(clone:)
        return if ExecutableFile.windows? || line_ending_setting(clone) != 'true'

        found = clone ? 'core.autocrlf=true in your Git settings' : "core.autocrlf=true for #{@root}"
        raise ArgumentError, Refusal.message(STATE, found, line_ending_step(clone))
      end

      # A clone inherits the account's and the system's settings and the files they include, read with clone's
      # environment; an update reads this checkout's own, as its merge does.
      def line_ending_setting(clone)
        (clone ? [%w[--global --includes], %w[--system --includes]] : [[]]).each do |scope|
          output, _, status = run_git('config', *scope, '--type=bool-or-str', '--get', 'core.autocrlf',
                                      like: clone ? 'clone' : 'config')
          return output.strip if status.success?
        end
        nil
      end

      def line_ending_step(clone)
        owner, rerun, command =
          if clone
            ['this account', 'the installer', %w[git config --global core.autocrlf input]]
          else
            ['this checkout', 'the update', ['git', '-C', @root, 'config', 'core.autocrlf', 'false']]
          end
        "turn conversion on checkout off for #{owner}, then rerun #{rerun}: #{Refusal.command(*command)}"
      end
    end
  end
end
