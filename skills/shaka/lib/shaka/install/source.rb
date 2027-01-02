# frozen_string_literal: true

require 'open3'
require 'uri'
require_relative 'checkout_git'
require_relative 'revision_check'
require_relative 'version'

module Shaka
  module Install
    # Records where copied skills came from; see install/README.md.
    class Source
      include RevisionCheck

      def initialize(root, names, tree)
        @root = root
        @names = names
        @tree = tree
      end

      def version
        path = File.join(@root, 'skills/shaka/lib/shaka/version.rb')
        Version.read(path)
      end

      def identity(hash)
        revision = git('rev-parse', '--verify', 'HEAD') if git('rev-parse', '--show-toplevel') == @root
        @mismatch = revision_mismatch(revision)
        exact = @mismatch.nil?
        { 'kind' => exact ? 'revision' : 'development', 'repository' => remote,
          'revision' => exact ? revision : nil, 'base_revision' => exact ? nil : revision,
          'content_sha256' => hash }
      end

      private

      def git(*) = git_raw(*)&.strip

      def git_raw(*)
        output, status = Open3.capture2(CheckoutGit.environment, 'git', '-C', @root, *, err: File::NULL)
        output if status.success?
      rescue Errno::ENOENT
        nil
      end

      def revision_files
        listed = git_raw('ls-tree', '-r', '-z', 'HEAD', '--', *@names.map { |name| "skills/#{name}" })
        return unless listed

        listed.split("\0").to_h do |entry|
          header, path = entry.split("\t", 2)
          mode, _type, object = header.split
          [path, [mode, object]]
        end
      end

      def selected_files
        paths = @names.flat_map do |name|
          @tree.entries(@root, name).select { |path| File.file?(path) }
        end
        paths.map { |path| path.delete_prefix("#{@root}/") }
      end

      def selected_directories
        @names.flat_map { |name| @tree.entries(@root, name).select { |path| File.directory?(path) } }
      end

      def remote
        return unless git('rev-parse', '--show-toplevel') == @root

        value = git('config', '--get', 'remote.origin.url')
        return value if value&.match?(/\Agit@[^:]+:.+/)

        url_remote(value)
      end

      def url_remote(value)
        return unless value

        address = URI.parse(value)
        ssh = address.scheme&.casecmp?('ssh')
        without_secrets(address, ssh) if (address.is_a?(URI::HTTP) || ssh) && address.host
      rescue URI::InvalidURIError
        nil
      end

      # An HTTP user may be a token and an SSH user may name a person, so only the shared
      # `git` account stays. The default SSH port is dropped so the URL matches the usual spelling.
      def without_secrets(address, ssh)
        user = address.user
        address.port = nil if ssh && address.port == 22
        address.user = ssh && user == 'git' ? 'git' : nil
        address.password = nil
        address.query = nil
        address.fragment = nil
        address.to_s
      end
    end
  end
end
