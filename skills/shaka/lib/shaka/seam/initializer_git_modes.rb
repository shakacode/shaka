# frozen_string_literal: true

require_relative '../trusted_path_resolver'

module Shaka
  class Seam
    # Shaka refuses committed scripts without Git's execute bit. Where core.fileMode is false, as Git
    # sets it on Windows, a plain `git add` never records that bit, so team setup stages the scripts with it.
    module InitializerGitModes
      private

      def record_wrapper_modes
        return unless git('config', '--type=bool', 'core.fileMode').first.strip == 'false'

        modes = wrapper_index_modes
        stage_wrappers(Initializer::LAYOUT.required.values - modes.keys)
        # Staging these again could replace content someone staged, so only name the command.
        stored = modes.reject { |_path, mode| mode == TrustedPathResolver::EXECUTABLE.first }.keys
        warn "shaka: #{TrustedPathResolver.record_execute_bit(stored)}" if stored.any?
      end

      def wrapper_index_modes
        listing = git('ls-files', '--stage', '--', *Initializer::LAYOUT.required.values).first
        listing.lines(chomp: true).to_h do |line|
          entry, path = line.split("\t", 2)
          [path, entry.split.first]
        end
      end

      def stage_wrappers(paths)
        return if paths.empty?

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
