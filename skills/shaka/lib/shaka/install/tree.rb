# frozen_string_literal: true

require 'digest'
require 'fileutils'
require_relative '../executable_file'
require_relative 'checkout_reference'
require_relative 'git_ignore'

module Shaka
  module Install
    ANTIGRAVITY_TOWERS = %w[mct-antigravity rct-antigravity].freeze
    TOWER_FILES = %w[.rb /actions.rb /client.rb /format.rb /transcript.rb].freeze

    # Validates the files required by the selected skills before copying or linking them.
    module SkillEntryPoints
      private

      def validate_skill_entry_points(skill, name, selection)
        return validate_jev_entry_points(skill, selection) if name == 'shaka-jev'

        helpers = name == 'shaka' ? shaka_helpers(selection) : []
        (['SKILL.md'] + helpers + tower_libs(helpers)).each { |entry| require_file(File.join(skill, entry)) }
        helpers.each { |entry| require_executable(File.join(skill, entry)) }
      end

      def validate_jev_entry_points(skill, selection)
        raise ArgumentError, 'shaka-jev requires shaka in the same package' unless selection.include?('shaka')

        %w[SKILL.md scripts/analyze scripts/analyze.rb].each { |entry| require_file(File.join(skill, entry)) }
        require_executable(File.join(skill, 'scripts/analyze'))
      end

      def shaka_helpers(sel) = ['scripts/shaka', *('scripts/antigravity-towers' if sel.intersect?(ANTIGRAVITY_TOWERS))]
      def tower_libs(helpers) = helpers.length > 1 ? TOWER_FILES.map { "lib/shaka/hosts/antigravity_towers#{it}" } : []

      def require_file(path) = (raise ArgumentError, "Missing skill entry point: #{path}" unless File.file?(path))

      def require_executable(helper)
        return if ExecutableFile.mode_bit_or_shebang?(helper)

        raise ArgumentError, "Skill helper is not executable: #{helper}"
      end
    end

    # Enumerates and hashes only regular package files and directories.
    class Tree
      include CheckoutReference
      include GitIgnore
      include SkillEntryPoints

      def initialize(names, source_root: nil, source_alias: nil)
        @names = names
        @source_root = source_root
        @source_alias = source_alias
      end

      # Every path on disk under the skill, including ignored files hosts can still read.
      def listing(root, name, selection: @names)
        skill = File.join(root, 'skills', name)
        raise ArgumentError, "Missing skill: #{skill}" unless File.directory?(skill) && !File.symlink?(skill)

        validate_skill_entry_points(skill, name, selection)

        Dir.glob('**/*', File::FNM_DOTMATCH, base: skill).grep_v(/\A\.{1,2}\z/).sort.map { |path| File.join(skill, path) }
      end

      # The package files: the listing without Git-ignored files, which the revision comparison skips.
      def entries(root, name, selection: @names)
        paths = listing(root, name, selection:)
        ignored = ignored_files(root, paths)
        without_ignored_only_directories(paths.reject { |path| ignored_path?(path, ignored) }, ignored)
      end

      def hash(root, names = @names, normalized: false)
        digest = Digest::SHA256.new
        names.each do |name|
          digest.update(name).update("\0")
          paths = entries(root, name, selection: names)
          add(digest, File.join(root, 'skills', name), root, normalized: normalized)
          paths.each { |path| add(digest, path, root, normalized: normalized) }
        end
        digest.hexdigest
      end

      def copy(source, target)
        @names.each do |name|
          destination = File.join(target, 'skills', name)
          FileUtils.mkdir_p(destination)
          directories = [[destination, safe_mode(File.stat(File.join(source, 'skills', name)).mode)]]
          entries(source, name).each do |path|
            copy_entry(path, source, target, directories)
          end
          directories.reverse_each { |path, mode| File.chmod(mode, path) }
        end
        File.chmod(0o755, File.join(target, 'skills'))
      end

      def reject_checkout_references(root, source)
        checkouts = [source, @source_alias].compact.uniq.map(&:b)
        @names.each do |name|
          entries(root, name).select { |path| File.file?(path) }.each do |path|
            content = File.binread(path)
            raise ArgumentError, "Checkout reference in package: #{path}" if references_checkout?(content, checkouts)
          end
        end
      end

      private

      # Drop a directory whose only contents are ignored; an empty untracked directory still counts as drift.
      # Sorted paths list children after their parent, so reverse order visits children first.
      def without_ignored_only_directories(paths, ignored)
        kept = []
        paths.reverse_each do |path|
          next if File.directory?(path) && contains?(ignored, path) && !contains?(kept, path)

          kept << path
        end
        kept.reverse
      end

      def contains?(entries, directory) = entries.any? { |entry| entry.start_with?("#{directory}/") }

      def copy_entry(path, source, target, directories)
        destination = File.join(target, path.delete_prefix("#{source}/"))
        validate_entry(path)
        if File.directory?(path)
          FileUtils.mkdir_p(destination)
          directories << [destination, safe_mode(File.stat(path).mode)]
        else
          FileUtils.mkdir_p(File.dirname(destination))
          FileUtils.cp(path, destination)
          File.chmod(safe_mode(File.stat(path).mode), destination)
        end
      end

      def add(digest, path, root, normalized: false)
        validate_entry(path)
        add_field(digest, path.delete_prefix("#{root}/"))
        mode = File.stat(path).mode & 0o777
        add_field(digest, (normalized ? safe_mode(mode) : mode).to_s)
        add_field(digest, File.file?(path) ? 'file' : 'directory')
        add_field(digest, File.file?(path) ? File.binread(path) : '')
      end

      def add_field(digest, value) = digest.update("#{value.bytesize}:").update(value)

      def safe_mode(mode) = mode & 0o755

      def validate_entry(path)
        raise ArgumentError, "Symlink in skill package: #{path}" if File.symlink?(path)
        raise ArgumentError, "Unsupported package entry: #{path}" unless File.file?(path) || File.directory?(path)

        forbidden = File.directory?(path) ? 0o5000 : 0o7000
        raise ArgumentError, "Special permission bits in skill: #{path}" if File.stat(path).mode.anybits?(forbidden)
      end
    end
  end
end
