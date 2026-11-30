# frozen_string_literal: true

require_relative 'refusal'

module Shaka
  module Install
    # Finds the registered checkout that a take-over moves the host links away from.
    module TakeOverOwner
      private

      # The checkout whose `shaka` links the host skills directories point at, other than this one. A registered
      # checkout running the installer is a candidate too, so its own hint works for a custom skills directory.
      def owning_checkout
        directories = @skills_dir ? [@skills_dir] : host_directories
        owners = candidates(directories, registered_source(@source)) - [Checkout.new(@selected).root]
        return Checkout.new(owners.first).tap(&:verify_directories) if owners.size == 1
        raise ArgumentError, no_owner_message(directories) if owners.empty?

        raise ArgumentError, "Several registered checkouts own Shaka links (#{owners.join(', ')}); " \
                             'a person must choose which to keep'
      end

      def host_directories = Official::HOSTS.values.uniq.map { |path| File.join(Dir.home, path) }

      def no_owner_message(directories)
        note = 'For a fresh install, follow the next step. To move an existing install, run its installer with ' \
               '--take-over and the new --directory, or pass --skills-dir for the folder that holds its Shaka link'
        Refusal.message('No other registered checkout owns the Shaka links', directories.join(', '), no_owner_step,
                        note:)
      end

      def no_owner_step
        retry_step = 'Repeat your installer command without --take-over'
        repository = @options[:repository]
        query_or_fragment = repository&.match?(%r{\A[a-z][a-z0-9+.-]*://[^?#]*[?#]}i)
        if query_or_fragment || (repository && Refusal.url(repository) != repository)
          return "#{retry_step}. Use a repository URL without credentials and authenticate through Git"
        end

        directory = ['--directory', @options[:directory]] if @options[:directory]
        Refusal.installer_command(@options.fetch(:installer), *directory, *selections(@options)) || retry_step
      end

      def candidates(directories, invoking)
        (link_owners(directories) + [invoking && Checkout.new(invoking).root]).compact.uniq
      end

      def link_owners(directories)
        directories.filter_map { |directory| link_owner(File.join(directory, 'shaka')) }.uniq
      end

      def link_owner(link)
        return unless File.symlink?(link)

        owner = File.dirname(File.realpath(link), 2)
        owner if File.file?(File.join(owner, '.git', Checkout::RECORD))
      rescue Errno::ENOENT, Errno::ELOOP
        nil
      end
    end
  end
end
