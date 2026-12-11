# frozen_string_literal: true

require_relative 'refusal'
require_relative 'take_over_approval'

module Shaka
  module Install
    # Finds the registered checkout that a take-over moves the host links away from.
    module TakeOverOwner
      private

      def checkout_lock_directories = [@checkout.root, @owner.root].map { |root| File.join(root, '.git') }.sort

      def take_over_source(invoking)
        path = @options[:approval_file]
        return owning_checkout(@selected, @skills_dir, registered_source(invoking)) unless path

        @approval = TakeOverApproval.new(path)
        Checkout.new(@approval.source).tap do |checkout|
          raise ArgumentError, 'Use the approved canonical source checkout' unless checkout.root == @approval.source

          checkout.verify_directories
        end
      end

      # Read the current owner while take-over holds both checkout locks.
      def take_over_record
        record = @owner.read_record or
          raise ArgumentError, "#{@owner.root} is no longer registered; run bin/install --take-over again"
        if @options[:recover_pending]
          verify_pending_source(record)
        elsif Package.codex_tower_record?(record) && record['pending_revision']
          raise ArgumentError, "The source tower installation has a pending revision. #{Display::TOWER_RECOVERY}"
        end

        record
      end

      def verify_pending_source(record)
        if Package.codex_tower_record?(record) && record['pending_revision'] == @approval.revision &&
           record.values_at('revision', 'pending_revision').include?(@owner.revision)
          return
        end

        raise ArgumentError, 'The source does not match the approved pending Codex tower revision'
      end

      def verify_prepared_destination
        return unless @approval
        return if @checkout.root == @approval.destination && File.directory?(File.join(@checkout.root, '.git'))

        raise ArgumentError, 'Prepare a dedicated take-over checkout at the approved revision first'
      end

      def verify_take_over_destination(owner)
        @approval&.verify_destination(@checkout)
        refuse_staged_destination(owner)
        verify_recovery_destination(owner) if Package.codex_tower_record?(owner)
      end

      def refuse_staged_destination(owner)
        return unless @approval || Package.codex_tower_record?(owner) || Package.codex_tower_record?(@checkout.record)
        return unless @checkout.staged_update?

        raise ArgumentError, 'The take-over destination has update staging. ' \
                             'Prepare a separate checkout at the approved revision.'
      end

      def verify_recovery_destination(owner)
        return unless @options[:recover_pending] || @owner.staged_update?

        verify_staged_source(owner) unless @options[:recover_pending]
        selection = [@checkout.repository, @checkout.branch, @checkout.release]
        return if selection == owner.values_at('repository', 'branch', 'release')

        raise ArgumentError, 'Tower update recovery must keep the source repository and branch or release'
      end

      def verify_staged_source(owner)
        revision = owner.fetch('revision')
        return if @owner.revision == revision && @checkout.revision == revision

        raise ArgumentError, "The source tower installation has update staging. #{Display::TOWER_RECOVERY}"
      end

      def preflight_take_over_links(links)
        @approval&.verify_links(links)
        links.each { |entry| entry.check(@checkout.root) }
      end

      def verify_take_over_approval(links)
        return unless @approval

        @approval.verify_source(@owner)
        @approval.verify_destination(@checkout)
        @approval.verify_links(links)
      end

      # The checkout whose `shaka` links the host skills directories point at, other than this one. A registered
      # checkout running the installer is a candidate too, so its own hint works for a custom skills directory.
      def owning_checkout(selected, skills_dir, invoking)
        directories = skills_dir ? [skills_dir] : host_directories
        owners = candidates(directories, invoking) - [Checkout.new(selected).root]
        return Checkout.new(owners.first).tap(&:verify_directories) if owners.size == 1
        raise ArgumentError, no_owner_message(directories) if owners.empty?

        raise ArgumentError, "Several registered checkouts own Shaka links (#{owners.join(', ')}); " \
                             'a person must choose which to keep'
      end

      def host_directories = Official::HOSTS.values.uniq.map { |path| File.join(Dir.home, path) }

      def no_owner_message(directories)
        note = "To move an existing installation, run the owner's installer with --take-over and the new " \
               '--directory, or add --skills-dir for the folder holding its Shaka link'
        Refusal.message('No other registered checkout owns the Shaka links', directories.join(', '),
                        'For a fresh install, rerun the same command without --take-over', note:)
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
