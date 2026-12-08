# frozen_string_literal: true

require 'shellwords'
require_relative 'refusal'

module Shaka
  module Install
    # Recognizes a manual pull of the registered branch and explains any other revision change.
    module CheckoutDrift
      def drifted? = revision != @record['revision'] && !pending?

      private

      # Only an update may record a pull, because it validates the fetched origin tree before advancing.
      def refuse_drift
        refuse_interrupted_tower_write
        return unless @record && drifted?
        return if !release? && @action == :update && pulled?

        raise ArgumentError, drift_message
      end

      def refuse_interrupted_tower_write
        return unless %i[install update].include?(@action) && Package.codex_tower_record?(@record)
        return unless @record['pending_revision'] || staging_path

        raise ArgumentError, "A Codex tower update has staging or a pending revision. #{Display::TOWER_RECOVERY}"
      end

      # A pull of the registered branch leaves HEAD between the recorded revision and origin.
      def pulled?
        ancestor?(@record['revision'], revision) && ancestor?(revision, "refs/remotes/origin/#{@branch}")
      end

      def ancestor?(older, newer)
        git('merge-base', '--is-ancestor', older, newer)
        true
      rescue ArgumentError
        false
      end

      def drift_message
        detail = "Installation revision changed outside the update procedure (recorded #{@record['revision'][0, 7]}, " \
                 "checkout #{revision[0, 7]})."
        return "#{detail} Release #{@release} must remain at its recorded commit." if release?

        return "#{detail} #{pulled_step}" if pulled?

        "#{detail} It must match #{Refusal.url(@repository)} #{@branch}. Next: #{drift_step}"
      end

      def pulled_step
        return Display::TOWER_RECOVERY if Package.codex_towers?(@record.dig('identity', 'skills'))

        "Run #{Shellwords.escape(helper)} install --update to record it."
      end

      # The same steps install --status gives: catch up a checkout that is behind, or keep local commits on
      # a branch, which an earlier attempt may already have made, and return to the record. reset --keep
      # refuses rather than overwrite an edited file.
      def drift_step
        recorded = @record['revision']
        return rewritten_step unless ancestor?(recorded, "refs/remotes/origin/#{@branch}")
        return Refusal.command('git', '-C', @root, 'merge', '--ff-only', recorded) if ancestor?(revision, recorded)

        name = "kept-#{git('rev-parse', '--short', 'HEAD')}"
        existing = kept(name)
        return occupied_step(name) if existing && existing != revision

        keep = "#{Refusal.command('git', '-C', @root, 'branch', name)} && " unless existing
        "#{keep}#{Refusal.command('git', '-C', @root, 'reset', '--keep', recorded)}"
      end

      # git branch refuses a name already in use, so a kept branch moved elsewhere leaves the choice to a person.
      def occupied_step(name)
        Refusal.decide("where to keep these commits, because branch #{name} already points at another commit",
                       'to compare them', Refusal.command('git', '-C', @root, 'log', '--oneline', '--left-right',
                                                          "#{name}...HEAD"))
      end

      def kept(name)
        git('rev-parse', '--verify', '--quiet', "refs/heads/#{name}")
      rescue ArgumentError
        nil
      end

      # Origin no longer has the recorded revision, so which history to trust is a person's choice.
      def rewritten_step
        Refusal.decide("which revision #{@branch} should use, because origin/#{@branch} no longer has the recorded one",
                       'to compare them', Refusal.command('git', '-C', @root, 'log', '--oneline', '--left-right',
                                                          "HEAD...origin/#{@branch}"))
      end

      def helper = File.join(@root, 'skills/shaka/scripts/shaka')
    end
  end
end
