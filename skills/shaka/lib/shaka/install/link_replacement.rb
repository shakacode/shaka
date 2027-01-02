# frozen_string_literal: true

module Shaka
  module Install
    # Replaces a symlink with a staged one. Tries atomic File.rename first; Windows refuses a
    # rename over a link to a folder, so falls back to removing the old link and restoring it if
    # the rename still fails.
    module LinkReplacement
      module_function

      def replace(staged, link)
        File.rename(staged, link)
      rescue SystemCallError
        raise unless File.symlink?(link)

        swap(staged, link)
      end

      def swap(staged, link)
        old = File.readlink(link)
        File.unlink(link)
        File.rename(staged, link)
      rescue SystemCallError
        File.symlink(old, link) if old && !File.symlink?(link) && !File.exist?(link)
        raise
      end
    end
  end
end
