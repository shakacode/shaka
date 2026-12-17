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

        paths = Initializer::LAYOUT.required.values - executable_in_index
        return if paths.empty?

        _output, error, status = git('add', '--chmod=+x', '--', *paths)
        return report_unstaged_wrappers(paths, error) unless status.success?

        warn "shaka: seam init staged #{paths.join(', ')}, because Git here does not record that a script is " \
             'executable unless told to. It committed nothing; commit them with the other generated files.'
      end

      def executable_in_index
        git('ls-files', '--stage', '--', *Initializer::LAYOUT.required.values).first.lines(chomp: true)
                                                                              .filter_map do |line|
          entry, path = line.split("\t", 2)
          path if entry.start_with?(TrustedPathResolver::EXECUTABLE.first)
        end
      end

      def report_unstaged_wrappers(paths, error)
        warn "shaka: seam init could not stage the generated scripts: #{error.strip}\n" \
             "#{TrustedPathResolver.record_execute_bit(paths)}"
      end
    end
  end
end
