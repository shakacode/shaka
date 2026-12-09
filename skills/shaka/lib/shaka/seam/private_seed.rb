# frozen_string_literal: true

require 'fileutils'
require_relative '../error'
require_relative '../trusted_config_source'
require_relative 'version_contract_plan'

module Shaka
  class Seam
    # Starts a worktree's private settings from another worktree's recovery copy.
    module PrivateSeed
      LAYOUT = Configuration::Layout::CURRENT

      private

      def seeding? = @options.key?(:from)

      def seeded_files
        extra = @options.keys - %i[root ref from]
        raise Error, "--from copies existing settings; omit #{extra.join(', ')}" if extra.any?

        copy = PrivateRecovery.new(root: @root, assign_identity: false).seed_files(@options[:from])
        copy = upgrade_seed(copy)
        copy.to_h { |relative, content| [File.join(private_root, relative), content] }
      end

      # Upgrade a snapshot in memory. A rejected migration leaves both worktrees and the backup alone.
      def upgrade_seed(copy)
        contract = File.basename(LAYOUT.contract)
        contents = copy.fetch(contract) { raise Error, "Recovery copy is missing #{contract}" }
        plan = VersionContractPlan.new(LAYOUT.contract, contents.dup.force_encoding('UTF-8'))
        return copy unless plan.legacy?

        patched = plan.build.fetch(:patched)
        validate_upgraded_seed(copy, patched)
        copy.merge(contract => patched.b)
      end

      def validate_upgraded_seed(copy, patched)
        data = YAML.safe_load(patched)
        schema = RepositoryConfig::Schema.new(root: @root, data:, available_commands: seed_wrappers(copy),
                                              candidate_commands: false)
        schema.validate
        review = RepositoryConfig::PostImplementationSchema.fold(data)
        RepositoryConfig.prompt_files(review:, opening: schema.opening_check, guidance: schema.project_guidance)
                        .each { |label, path| validate_seed_prompt(copy, label, path) }
      end

      def seed_wrappers(copy)
        commands = LAYOUT.commands.filter_map do |name, path|
          name if copy.key?(path.delete_prefix("#{PrivateRecovery::PRIVATE_DIRECTORY}/"))
        end
        missing = LAYOUT.required.keys - commands
        raise Error, "Recovery copy is missing required wrappers: #{missing.join(', ')}" unless missing.empty?
        if (commands & LAYOUT.optional.keys).one?
          raise Error, 'Private validate-local and trigger-hosted-ci must be present together'
        end

        commands
      end

      def validate_seed_prompt(copy, label, path)
        return TrustedConfigSource.new(root: @root).read_prompt(path, @ref, label) unless private_seed_prompt?(path)

        text = seeded_prompt_text(copy, path)
        raise Error, "Recovery copy is missing #{label} #{path}" unless text

        error = ReviewPrompt.file_error(text.bytesize) { text }
        raise Error, "#{label} #{path} #{error}" if error
      end

      def private_seed_prompt?(path)
        return true if Configuration::PrivateInventory.private_path?(root: @root, path:)

        case_insensitive_checkout? && Configuration::PrivateInventory.private_path?(root: @root, path: path.downcase)
      end

      def seeded_prompt_text(copy, path)
        relative = File.expand_path(path, @root).delete_prefix("#{@root}/").split('/', 3)[2]
        return copy[relative] if copy.key?(relative)
        return unless relative && case_insensitive_checkout?

        copy.find { |name, _| name.casecmp?(relative) }&.last
      end

      # Compare an existing directory entry so this also works for linked worktrees with a .git file.
      def case_insensitive_checkout?
        File.identical?(File.join(@root, '.git'), File.join(@root, '.GIT'))
      end

      # Seeded copies may hold files setup never generates, such as a custom review prompt.
      def preflight_files(files)
        return super unless seeding?

        files.each { |path, content| seeded_file_present?(path, content, seeded_mode(path)) }
      end

      def write_files(files)
        return super unless seeding?

        preflight_directories
        FileUtils.mkdir_p(private_root)
        files.each { |path, content| write_seeded_file(path, content) }
      end

      def write_seeded_file(path, content)
        mode = seeded_mode(path)
        return if seeded_file_present?(path, content, mode)

        assert_inside_private_root!(existing_parent(File.dirname(path)))
        FileUtils.mkdir_p(File.dirname(path))
        assert_inside_private_root!(File.dirname(path))
        File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
          file.write(content)
          file.chmod(mode)
        end
      end

      # Matches the recovery copy's mode rule so an interrupted seed resumes like setup.
      def seeded_mode(path) = path.start_with?(File.join(private_root, 'bin/')) ? 0o755 : 0o644

      def private_root = File.join(@root, PrivateRecovery::PRIVATE_DIRECTORY)

      def assert_inside_private_root!(directory)
        return if "#{File.realpath(directory)}/".start_with?("#{File.realpath(private_root)}/")

        raise Error, "Refusing unsafe directory: #{directory.delete_prefix("#{@root}/")}"
      end

      def seeded_file_present?(path, content, mode)
        return false unless File.exist?(path) || File.symlink?(path)
        return true if File.file?(path) && !File.symlink?(path) && (File.stat(path).mode & 0o7777) == mode &&
                       File.binread(path) == content

        raise Error, "Refusing existing destination: #{path.delete_prefix("#{@root}/")}"
      end
    end
  end
end
