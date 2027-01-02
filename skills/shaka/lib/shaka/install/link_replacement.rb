# frozen_string_literal: true

require_relative '../executable_file'

module Shaka
  module Install
    # Replaces a symlink with a staged one. Tries atomic File.rename first; on Windows, where
    # renaming over a link to a folder fails, falls back to removing the old link and restoring
    # it if the rename still fails.
    module LinkReplacement
      module_function

      def replace(staged, link, windows: ExecutableFile.windows?)
        File.rename(staged, link)
      rescue SystemCallError
        raise unless windows && File.symlink?(link)

        swap(staged, link)
      end

      def swap(staged, link)
        old = File.readlink(link)
        File.unlink(link)
        File.rename(staged, link)
      rescue SystemCallError, SignalException
        File.symlink(old, link) if old && !File.symlink?(link) && !File.exist?(link)
        raise
      end
    end
  end
end
