# frozen_string_literal: true

require 'rbconfig'
require_relative 'source'
require_relative 'directory_safety'
require_relative '../executable_file'
require_relative 'refusal'

module Shaka
  module Install
    # Explains why a direct-linked checkout did not match HEAD on the failure path.
    module RevisionMismatch
      private

      def mismatch_message
        detail = revision_mismatch
        return 'Installation files differ from the checkout revision' unless detail

        "Installation files differ from the checkout revision (#{detail})"
      end

      def revision_mismatch
        return 'checkout is not a Git repository root' unless git('rev-parse', '--show-toplevel') == @root
        return 'checkout has no HEAD commit' unless git('rev-parse', '--verify', 'HEAD')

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
        modes = tracked.keys.reject { |path| matching_modes?({ path => tracked[path] }) }
        return "file modes differ from HEAD: #{Refusal.paths(modes)}" unless modes.empty?

        blobs = mismatched_blobs(tracked)
        return if blobs.empty?

        note = crlf_in_mismatch?(blobs) ? ' with CRLF line endings' : ''
        "file bytes differ from HEAD#{note}: #{Refusal.paths(blobs)}"
      end

      def mismatched_blobs(tracked) = tracked.each_slice(100).flat_map { |batch| mismatched_blob_batch(batch) }

      def mismatched_blob_batch(batch)
        hashes = blob_hashes(batch)
        return batch.map(&:first) unless hashes.size == batch.size

        batch.zip(hashes).filter_map { |(path, (_, object)), hash| path if hash != object }
      end

      def blob_hashes(batch)
        paths = batch.map { |path,| File.join(@root, path) }
        git_raw('hash-object', '--no-filters', '--', *paths).to_s.lines.map(&:strip)
      end

      def crlf_in_mismatch?(blobs)
        output = git_raw('ls-files', '--eol', '-z', '--', *blobs.first(Refusal::PATH_LIMIT))
        output.to_s.split("\0").any? { |entry| entry.match?(%r{\Ai/lf\s+w/(?:crlf|mixed)\b}) }
      end
    end

    # Direct links require an exact revision and protected files, not normalized copies.
    class DirectSource < Source
      include DirectorySafety
      include RevisionMismatch

      def identity(hash)
        verify_modes
        verify_helper
        data = super
        raise ArgumentError, mismatch_message unless data['kind'] == 'revision'

        { 'schema_version' => 1, 'package_id' => nil, 'version' => version, 'skills' => @names, 'source' => data }
      end

      private

      # On Windows this starts the incoming shaka.rb with this revision's argv. Windows installs
      # therefore refuse an update that moves the files it names; test/shaka_command_test.rb says so.
      def verify_helper
        command = ExecutableFile.helper_command(File.join(@root, 'skills/shaka/scripts/shaka'))
        output, status = Open3.capture2e({ 'SHAKA_RUBY' => RbConfig.ruby }, *command, '--help', chdir: @root)
        raise ArgumentError, "Incoming Shaka helper failed verification: #{output.strip}" unless status.success?
      end

      def verify_modes
        entries = skill_paths.to_h { |path| [path, File.lstat(path)] }
        writable = entries.select { |_, entry| writable?(entry) }.keys
        foreign = entries.reject { |_, entry| trusted_owner?(entry) }.keys
        # Ownership comes first: chmod cannot fix a file another account owns.
        refuse_foreign(foreign) unless foreign.empty?
        refuse_writable(writable) unless writable.empty?
      end

      # A symlink's own mode bits grant nothing, and Linux reports every symlink as 0777.
      def writable?(entry) = !entry.symlink? && entry.mode.anybits?(0o022)

      def skills_root = File.join(@root, 'skills')

      def skill_paths
        [skills_root] + @names.flat_map { |name| [File.join(skills_root, name)] + @tree.listing(@root, name) }
      end

      def refuse_writable(paths)
        raise ArgumentError, Refusal.message('Installation skills are group or world writable',
                                             Refusal.paths(paths), Refusal.command('chmod', '-R', 'go-w', skills_root))
      end

      def refuse_foreign(paths)
        raise ArgumentError, Refusal.message(
          'Installation skills belong to another account', Refusal.paths(paths),
          Refusal.decide('whether to trust these files', 'to see their owners',
                         Refusal.command('ls', '-ln', *paths.first(Refusal::PATH_LIMIT)))
        )
      end
    end
  end
end
