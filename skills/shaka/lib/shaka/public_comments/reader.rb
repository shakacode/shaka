# frozen_string_literal: true

require_relative '../error'
require_relative 'authors'
require_relative 'bounded_list'
require_relative 'threads'
require_relative '../configuration/trust_config'

module Shaka
  module PublicComments
    # Reads one issue or PR discussion at a stable visibility and PR head.
    class Reader
      MAX_COMMENT_PAGES = 10
      def initialize(github, trust_config: nil, machine_path: TrustConfig::MACHINE_PATH)
        @github = github
        @trust_config = trust_config
        @machine_path = machine_path
      end

      def call(issue_only: false, expected_head: nil, merged: false)
        pull = read_pull(issue_only, expected_head, merged)
        visibility = repository_visibility
        config, base_oid = public_config if visibility == 'public'
        items = fetch_items(issue_only:, merged:)
        threads, index = issue_only || merged ? [[], nil] : Threads.new(@github).call
        screened = screen(items, visibility, config, index)
        verify_context(pull, visibility, base_oid, config)
        verify_machine_config(config) if visibility == 'public' && !@trust_config
        packet(pull, visibility, config, threads, screened)
      end

      private

      def read_pull(issue_only, expected_head, merged)
        return pr_snapshot(expected_head, merged ? 'MERGED' : 'OPEN') unless issue_only

        raise Error, 'Merged PR mode does not apply to issues.' if merged

        issue_head(expected_head)
      end

      def screen(items, visibility, config, index)
        Authors.new(@github, public_repo: visibility == 'public', trust_config: config)
               .screen(items, thread_index: index)
      end

      def packet(pull, visibility, config, threads, screened)
        { 'visibility' => visibility, 'head' => pull && pull['headRefOid'],
          'review_threads' => threads, 'trust_sources' => config ? config[:sources] : [] }.merge(screened)
      end

      def pr_snapshot(expected, state)
        raise Error, 'Expected a full PR head.' unless expected.is_a?(String) && expected.match?(/\A[0-9a-f]{40}\z/)

        pull = snapshot_in_state(state)
        return { 'state' => state, 'headRefOid' => expected.dup } if expected == pull['headRefOid']

        raise Error, 'Pull request head no longer matches the expected head.'
      end

      def issue_head(expected)
        raise Error, 'Issue comments have no expected PR head.' unless expected.nil?

        issue = @github.api("repos/#{@github.repository}/issues/#{@github.number}")
        raise Error, 'Expected a GitHub issue, not a pull request.' if issue.key?('pull_request')

        nil
      end

      def snapshot_in_state(state)
        pull = @github.snapshot
        raise Error, "PR must be #{state.downcase} for a comment read." unless pull['state'] == state

        pull
      end

      def public_config
        loader = TrustConfig.new(@github, machine_path: @machine_path)
        base_oid = loader.default_base_oid unless @trust_config

        [@trust_config || loader.load(base_oid: base_oid), base_oid]
      end

      def verify_context(pull, visibility, base_oid, config)
        verify_pull_context(pull) if pull
        verify_default_config(base_oid, config[:sources]) if base_oid
        raise Error, 'Repository visibility changed during comment read.' unless repository_visibility == visibility
      end

      def verify_pull_context(pull)
        expected_head = pull.fetch('headRefOid')
        latest = snapshot_in_state(pull.fetch('state'))
        raise Error, 'PR head changed during comment read.' unless latest['headRefOid'] == expected_head
      end

      def verify_default_config(base_oid, sources)
        loader = TrustConfig.new(@github, machine_path: @machine_path)
        current = loader.default_base_oid
        loader.verify_repository_source(sources, current) unless current == base_oid
      end

      def verify_machine_config(config)
        TrustConfig.new(@github, machine_path: @machine_path).verify_machine_source(config[:sources])
      end

      def repository_visibility
        metadata = @github.api("repos/#{@github.repository}")
        visibility = metadata['visibility']
        raise Error, 'Repository visibility is unavailable.' unless %w[public private internal].include?(visibility)

        visibility
      end

      def fetch_items(issue_only:, merged:)
        prefix = "repos/#{@github.repository}"
        number = @github.number
        items = { 'issue_comments' => fetch_page("#{prefix}/issues/#{number}/comments") }
        return items if issue_only

        items['review_summaries'] = fetch_page("#{prefix}/pulls/#{number}/reviews")
        items['inline_comments'] = fetch_page("#{prefix}/pulls/#{number}/comments")
        merged ? only_submitted_reviews(items) : items
      end

      def only_submitted_reviews(items)
        reviews = items.fetch('review_summaries').select do |review|
          review['state'] != 'PENDING' && review['submitted_at']
        end
        review_ids = reviews.filter_map { |review| review['id'] }.to_set
        inline_comments = items.fetch('inline_comments').select do |comment|
          review_ids.include?(comment['pull_request_review_id'])
        end
        items.merge('review_summaries' => reviews, 'inline_comments' => inline_comments)
      end

      def fetch_page(path)
        BoundedList.new(@github, max_pages: MAX_COMMENT_PAGES, label: 'GitHub comment list').call(path)
      end
    end
  end
end
