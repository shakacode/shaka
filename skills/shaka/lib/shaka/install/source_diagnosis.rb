# frozen_string_literal: true

module Shaka
  module Install
    # Throwaway diagnosis for issue 1637: prints what the revision check sees. Never merged.
    module SourceDiagnosis
      KEYS = %w[core.autocrlf core.eol].freeze

      private

      def diagnose
        revision = git('rev-parse', '--verify', 'HEAD')
        exact = exact_revision?(revision)
        say("exact=#{exact} root=#{@root.inspect} toplevel=#{git('rev-parse', '--show-toplevel').inspect}")
        say("revision=#{revision.inspect}")
        KEYS.each { |key| say("#{key}: #{setting(key).inspect}") }
        diagnose_files unless exact
      end

      def say(message) = warn("DIAG   #{message}")

      def setting(key) = git_raw('config', '--show-origin', '--show-scope', '--get-all', key).to_s.strip

      def diagnose_files
        tracked = revision_files
        return say('no tracked files') unless tracked

        diagnose_set(tracked)
        diagnose_blobs(tracked)
      end

      def diagnose_set(tracked)
        selected = selected_files
        say("only tracked=#{(tracked.keys - selected).first(5)}")
        say("only selected=#{(selected - tracked.keys).first(5)}")
        say("directories=#{tracked_directories?(tracked)} modes=#{matching_modes?(tracked)}")
        say("status=#{git_raw('status', '--porcelain', '--untracked-files=all', '--', 'skills').inspect}")
      end

      def diagnose_blobs(tracked)
        differing = tracked.reject { |path, (_mode, object)| raw_hash(path) == object }
        say("blob mismatches=#{differing.size} of #{tracked.size}")
        differing.first(6).each { |path, (mode, object)| say("  #{path} mode=#{mode} #{returns(path, object)}") }
      end

      def raw_hash(path) = git('hash-object', '--no-filters', '--', File.join(@root, path))

      def returns(path, object)
        disk = File.binread(File.join(@root, path)).include?("\r")
        "cr_on_disk=#{disk} cr_in_blob=#{git_raw('cat-file', 'blob', object).to_s.b.include?("\r")}"
      end
    end
  end
end
