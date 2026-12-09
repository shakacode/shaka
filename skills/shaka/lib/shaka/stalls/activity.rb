# frozen_string_literal: true

require 'time'
require_relative '../publication/agent_post'

module Shaka
  class Stalls
    # Reads when a PR's agent last acted, from GitHub's timestamps, never the agent's own Last observed
    # activity cell, whose time zone is free text. Three things count: the last description edit, the
    # head commit, and comments in Shaka's own format from accounts with write access. Bots, other tools'
    # markers, and comments from anyone else do not.
    class Activity
      # Agents post under a maintainer's login. The association prefilters; the permission lookup decides.
      ASSOCIATIONS = %w[OWNER MEMBER COLLABORATOR].freeze
      SHAKA_OPENING = /\A(?:<!-- shaka:|#{AgentPost::IDENTITY})/
      PENDING_RUNS = %w[QUEUED IN_PROGRESS WAITING PENDING REQUESTED].freeze
      PENDING_STATES = %w[PENDING EXPECTED].freeze

      # Logins whose Shaka-format comments could count, so the caller can look up their permission once.
      def self.commenters(pulls)
        pulls.flat_map { Array(it.dig('comments', 'nodes')) }.select { candidate?(it) }
             .map { it.dig('author', 'login') }.uniq
      end

      def self.candidate?(comment)
        body = comment['body'].to_s.lstrip
        ASSOCIATIONS.include?(comment['authorAssociation']) && !bot?(comment['author']) &&
          body.match?(SHAKA_OPENING) && !body.start_with?(ALERT_MARK)
      end

      def self.bot?(actor) = actor.is_a?(Hash) && (actor['__typename'] == 'Bot' || AgentPost.bot?(actor['login']))

      # `writers` holds the logins with write access; nil trusts the association alone.
      def initialize(writers: nil)
        @writers = writers
      end

      # The latest activity the scan can prove. A bot that edited the description last hides when the agent
      # last edited it, so the description then counts from creation.
      def since(pull)
        times = [bot_edited?(pull) ? pull['createdAt'] : pull['lastEditedAt'] || pull['createdAt'],
                 head_commit(pull)&.dig('committedDate')]
        times += comments(pull).select { counts?(it) }.map { it['lastEditedAt'] || it['createdAt'] }
        times.compact.map { Time.iso8601(it) }.max
      end

      # The latest the hidden activity can be: the agent's last description edit came before the bot's.
      def latest_possible(pull)
        [since(pull), bot_edited?(pull) ? Time.iso8601(pull['lastEditedAt']) : nil].compact.max
      end

      def bot_edited?(pull) = self.class.bot?(pull['editor']) && !pull['lastEditedAt'].nil?

      # The rollup reports FAILURE while another check still runs, so each check's own state decides.
      def pending_checks?(pull)
        rollup = head_commit(pull)&.dig('statusCheckRollup') || {}
        PENDING_STATES.include?(rollup['state']) || Array(rollup.dig('contexts', 'nodes')).any? do |check|
          PENDING_RUNS.include?(check['status']) || PENDING_STATES.include?(check['state'])
        end
      end

      private

      def counts?(comment)
        self.class.candidate?(comment) && (@writers.nil? || @writers.include?(comment.dig('author', 'login')))
      end

      def head_commit(pull) = pull.dig('commits', 'nodes', 0, 'commit')

      def comments(pull) = Array(pull.dig('comments', 'nodes'))
    end
  end
end
