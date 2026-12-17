# frozen_string_literal: true

require_relative '../trusted_path_resolver'

module Shaka
  class Seam
    # Shaka refuses committed scripts without Git's execute bit. Where core.fileMode is false, as Git
    # sets it on Windows, a plain `git add` never records that bit, so team setup stages the scripts it
    # just created with it. It leaves every script that was already there, or that Git tracks, alone.
    module InitializerGitModes
      private

      def missing_wrappers
        Initializer::LAYOUT.required.values.reject { File.exist?(Configuration::Paths.at(@root, it)) }
      end

      def stage_created_wrappers(created)
        return if created.empty? || git('config', '--type=bool', 'core.fileMode').first.strip != 'false'

        tracked, error, status = git('ls-files', '--', *created)
        return report_unstaged(created, error) unless status.success?

        paths = created - tracked.lines(chomp: true)
        stage_executable(paths) if paths.any?
      end

      def stage_executable(paths)
        _output, error, status = git('add', '--chmod=+x', '--', *paths)
        return report_unstaged(paths, error) unless status.success?

        warn "shaka: seam init staged #{paths.join(', ')}, because Git here does not record that a script is " \
             'executable unless told to. It committed nothing; commit them with the other generated files.'
      end

      def report_unstaged(paths, error)
        warn "shaka: seam init could not stage the generated scripts. Git said: #{error.strip}\n" \
             "Fix that first. #{TrustedPathResolver.record_execute_bit(paths)}"
      end
    end
  end
end
