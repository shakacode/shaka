# frozen_string_literal: true

require 'open3'
require_relative '../../../../skills/shaka/lib/shaka/configuration'

module Shaka
  module Evaluation
    # A separate object database exposes historical source and selected review settings only.
    class ReviewReplayFixture
      SHA = /\A[0-9a-f]{40}\z/
      GIT_CONFIG = %w[-c core.hooksPath=/dev/null -c core.fsmonitor=false -c core.attributesFile=/dev/null].freeze
      GIT_ENVIRONMENT = %w[GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
                           GIT_OBJECT_DIRECTORY GIT_DIR GIT_WORK_TREE GIT_IMPLICIT_WORK_TREE GIT_GRAFT_FILE
                           GIT_INDEX_FILE GIT_REPLACE_REF_BASE GIT_PREFIX GIT_SHALLOW_FILE
                           GIT_COMMON_DIR GIT_CEILING_DIRECTORIES].to_h { |name| [name, nil] }
                                                                  .merge('GIT_NO_REPLACE_OBJECTS' => '1',
                                                                         'GIT_CONFIG_NOSYSTEM' => '1',
                                                                         'GIT_CONFIG_GLOBAL' => File::NULL,
                                                                         'GIT_ATTR_NOSYSTEM' => '1').freeze

      def initialize(source:, root:, row:)
        @source = source
        @root = root
        @base, @head = row.values_at('base', 'head')
      end

      def prepare(criteria)
        git(@root, 'init', '--quiet', '--template=')
        git(@root, 'fetch', '--quiet', '--no-tags', '--no-write-fetch-head', @source, @head)
        merge_base = git(@root, 'merge-base', @base, @head).strip
        raise ArgumentError, 'Recorded base is not an ancestor of the reviewed commit' unless merge_base == @base

        snapshot = criteria_commit(criteria)
        git(@root, 'checkout', '--quiet', '--force', '--detach', @head)
        snapshot
      end

      def self.entries(source, ref)
        output, error, status = Open3.capture3(GIT_ENVIRONMENT, 'git', '-C', source, 'ls-tree', '-r', '-z', ref,
                                               stdin_data: '', binmode: true)
        raise IOError, "Cannot read criteria commit: #{error.strip}" unless status.success?

        output.split("\0").select { |entry| regular_settings?(entry) }
      end

      def self.validate_contract(source, ref, entries)
        contract = Configuration::Paths::CONTRACT
        return unless entries.any? { |entry| entry.end_with?("\t#{contract}") }

        probe = ->(*args) { Open3.capture3(GIT_ENVIRONMENT, 'git', *args, binmode: true) }
        capture = ->(_git, *args) { contract_output(probe, args) }
        Configuration.review_at_commit(root: source, ref:, git: 'git', capture:, probe:)
      rescue Shaka::Error => e
        raise IOError, "Review settings at #{ref}: #{e.message}"
      end

      def self.contract_output(probe, args)
        output, error, status = probe.call(*args)
        raise Shaka::Error, "Cannot read review settings: #{error.strip}" unless status.success?

        output
      end
      private_class_method :contract_output

      def self.agents_path?(path)
        path == 'AGENTS.md' || path.end_with?('/AGENTS.md')
      end

      def self.regular_settings?(entry)
        meta, path = entry.split("\t", 2)
        if %w[.agents .agents/shaka].include?(path)
          raise IOError, 'Use regular files for the projected reviewer settings and criteria'
        end
        return false unless agents_path?(path) || path.start_with?('.agents/shaka/')
        return true if meta.start_with?('100644 blob ', '100755 blob ')

        raise IOError, 'Use regular files for the projected reviewer settings and criteria'
      end

      private

      def criteria_commit(ref)
        entries = self.class.entries(@source, ref).filter_map { |entry| copy_entry(entry) }
        git(@root, 'update-index', '-z', '--index-info', input: entries.join)
        tree = git(@root, 'write-tree').strip
        git(@root, '-c', 'user.name=Shaka Eval', '-c', 'user.email=eval@example.invalid',
            'commit-tree', tree, '-m', 'Review settings').strip
      end

      def copy_entry(entry)
        meta, path = entry.split("\t", 2)
        mode, _type, oid = meta.split

        data = git(@source, 'cat-file', 'blob', oid)
        blob = git(@root, 'hash-object', '-w', '--stdin', input: data).strip
        "#{mode} #{blob}\t#{path}\0"
      end

      def git(root, *args, input: '')
        output, error, status = Open3.capture3(GIT_ENVIRONMENT, 'git', *GIT_CONFIG, '-C', root, *args,
                                               stdin_data: input, binmode: true)
        raise IOError, "git #{args.first} failed: #{error.strip}" unless status.success?

        output
      end
    end
  end
end
