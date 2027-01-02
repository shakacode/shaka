# frozen_string_literal: true

require_relative '../executable_file'
require_relative 'refusal'

module Shaka
  module Install
    # Compares a checkout's skill files against HEAD and names the first discrepancy, or nil when exact.
    module RevisionCheck
      private

      def revision_mismatch(revision)
        return 'checkout is not a Git repository root' unless revision

        tracked = revision_files
        return 'could not read tracked files at HEAD' unless tracked

        file_list_mismatch(tracked) || directory_mismatch(tracked) || status_mismatch || content_mismatch(tracked)
      end

      def file_list_mismatch(tracked)
        selected = selected_files
        extra = (selected - tracked.keys).sort
        return "untracked files: #{Refusal.paths(extra)}" unless extra.empty?

        missing = (tracked.keys - selected).sort
        "missing tracked files: #{Refusal.paths(missing)}" unless missing.empty?
      end

      def directory_mismatch(tracked)
        missing = @names.reject { |name| tracked.keys.any? { |path| path.start_with?("skills/#{name}/") } }
        return "skills missing from HEAD: #{missing.join(', ')}" unless missing.empty?

        dirs = untracked_directories(tracked)
        "untracked directories: #{Refusal.paths(dirs)}" unless dirs.empty?
      end

      def untracked_directories(tracked)
        selected_directories.map { |dir| dir.delete_prefix("#{@root}/") }
                            .reject { |rel| tracked.keys.any? { |path| path.start_with?("#{rel}/") } }.sort
      end

      def status_mismatch
        changes = git('status', '--porcelain', '--untracked-files=all', '--', *@names.map { |name| "skills/#{name}" })
        return if changes == ''

        paths = changes.to_s.lines.map { |line| line.lstrip.sub(/\A\S+\s+/, '').chomp }
        paths.empty? ? 'Git status could not be read' : "uncommitted changes: #{Refusal.paths(paths)}"
      end

      def content_mismatch(tracked)
        modes = mismatched_modes(tracked)
        return "file modes differ from HEAD: #{Refusal.paths(modes)}" unless modes.empty?

        blob_mismatch(tracked)
      end

      def blob_mismatch(tracked)
        blobs = []
        tracked.each_slice(100) do |batch|
          found = mismatched_blob_batch(batch)
          return 'could not hash skill files with Git' unless found

          blobs.concat(found)
        end
        return if blobs.empty?

        note = crlf_in_mismatch?(blobs) ? ' with CRLF line endings' : ''
        "file bytes differ from HEAD#{note}: #{Refusal.paths(blobs)}"
      end

      # Windows reports no execute bit for an extensionless file, so there only the blob and the
      # writable check can tell a changed file from the revision. Only the execute bit is waived, not a
      # symlink or submodule entry that Git wrote out as a plain file.
      def matching_modes?(tracked, windows: ExecutableFile.windows?)
        mismatched_modes(tracked, windows:).empty?
      end

      def mismatched_modes(tracked, windows: ExecutableFile.windows?)
        tracked.keys.reject { |path| matching_mode?(path, tracked[path][0], windows:) }
      end

      def matching_mode?(path, mode, windows:)
        file_mode = File.stat(File.join(@root, path)).mode
        expected = file_mode.anybits?(0o100) ? '100755' : '100644'
        file_mode.nobits?(0o002) && (mode == expected || (windows && %w[100644 100755].include?(mode)))
      end

      def mismatched_blob_batch(batch)
        hashes = blob_hashes(batch)
        return unless hashes&.size == batch.size

        batch.zip(hashes).filter_map { |(path, (_, object)), hash| path if hash != object }
      end

      def blob_hashes(batch)
        paths = batch.map { |path,| File.join(@root, path) }
        git_raw('hash-object', '--no-filters', '--', *paths)&.lines&.map(&:strip)
      end

      def crlf_in_mismatch?(blobs)
        output = git_raw('ls-files', '--eol', '-z', '--', *blobs.first(Refusal::PATH_LIMIT))
        output.to_s.split("\0").any? { |entry| entry.match?(%r{\Ai/lf\s+w/(?:crlf|mixed)\b}) }
      end
    end
  end
end
