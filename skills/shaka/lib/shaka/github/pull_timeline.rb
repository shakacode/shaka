# frozen_string_literal: true

require 'time'
require_relative '../error'
require_relative '../attention'
require_relative '../task_qa'
require_relative '../publication/throughput_stats'

module Shaka
  # Reads when the pull request opened, waited on a person, and closed, and its commits, for the description's timings.
  class PullTimeline
    QUERY = <<~GRAPHQL.freeze
      query($owner: String!, $name: String!, $number: Int!, $cursor: String) {
        repository(owner: $owner, name: $name) {
          pullRequest(number: $number) {
            state createdAt mergedAt closedAt
            firstCommit: commits(first: 1) { nodes { commit { committedDate } } }
            headCommit: commits(last: 1) { nodes { commit { #{ThroughputLine::HEAD_CHECKS} } } }
            commits(last: 100) { nodes { commit { oid tree { oid } } } }
            timelineItems(first: 100, after: $cursor, itemTypes: [LABELED_EVENT, UNLABELED_EVENT]) {
              pageInfo { hasNextPage endCursor }
              nodes {
                __typename
                ... on LabeledEvent { createdAt label { name } }
                ... on UnlabeledEvent { createdAt label { name } }
              }
            }
          }
        }
      }
    GRAPHQL
    MAX_PAGES = 10

    # Publishing decisions changes the labels just after the body is written, so the body shows that change now:
    # an answer wait replaces every other attention label, and no decisions drop only the answer label.
    def self.with_decisions(timeline, content, now = Time.now.utc)
      decisions = content['decisions']
      return timeline unless decisions.is_a?(Array) && timeline.key?('labels')

      answer = Attention::LABELS.fetch('answer')
      dropped = decisions.empty? ? [answer] : Attention::QA_LABELS.values - [answer]
      events = dropped.map { |name| { 'name' => name, 'added' => false, 'at' => now } }
      events << { 'name' => answer, 'added' => true, 'at' => now } unless decisions.empty?
      timeline.merge('labels' => [*timeline['labels'], *events])
    end

    def initialize(github, qa_wait: false)
      @github = github
      @qa_wait = qa_wait
    end

    # Returns the timeline, or why GitHub could not supply it, so a failed read never blocks publication.
    def call
      @qa_recorded = false
      read_pages
    rescue Error, KeyError, TypeError, ArgumentError => e
      { 'unavailable' => e.message }
    end

    private

    def read_pages
      events = []
      cursor = nil
      MAX_PAGES.times do
        pull = page(cursor)
        items = pull['timelineItems']
        events.concat(label_events(items['nodes']))
        return timeline(pull, events) unless items.dig('pageInfo', 'hasNextPage')

        cursor = items.dig('pageInfo', 'endCursor')
      end
      raise Error, "The label timeline has more than #{MAX_PAGES} pages."
    end

    def page(cursor)
      owner, name = @github.repository.split('/')
      variables = { owner:, name:, number: @github.number, cursor: }
      pull = @github.graphql(QUERY, variables).dig('repository', 'pullRequest')
      return pull if pull.is_a?(Hash) && pull['timelineItems'].is_a?(Hash)

      raise Error, 'GitHub did not report the pull request timeline.'
    end

    def label_events(nodes)
      Array(nodes).grep(Hash).filter_map do |node|
        label = node.dig('label', 'name').to_s.downcase
        added = node['__typename'] == 'LabeledEvent'
        @qa_recorded = true if label == TaskQa::KEY && added
        next unless attention_label?(label)

        { 'name' => label, 'added' => added, 'at' => Time.iso8601(node['createdAt']) }
      end
    end

    def attention_label?(label)
      return true if Attention::LABELS.value?(label)
      return false unless label == Attention::QA_LABEL && @qa_recorded

      @qa_wait = @qa_wait.call if @qa_wait.respond_to?(:call)
      @qa_wait
    end

    def timeline(pull, events)
      first = pull.dig('firstCommit', 'nodes', 0, 'commit', 'committedDate')
      {
        'opened' => Time.iso8601(pull.fetch('createdAt')),
        'first_commit' => first && Time.iso8601(first),
        'ci_started_at' => ci_started_at(pull),
        'merged' => pull['mergedAt'] && Time.iso8601(pull['mergedAt']),
        # A reopened pull request keeps its old closedAt.
        'closed' => pull['state'] == 'CLOSED' ? Time.iso8601(pull['closedAt']) : nil,
        # GitHub lists the timeline in order; sort_by is unstable and would reorder events within one second.
        'labels' => events,
        # The latest commits and their trees, so the measured steps can tell which call-log records are this
        # pull request's.
        'commits' => commits(pull).map { |commit| { 'oid' => commit['oid'], 'tree' => commit.dig('tree', 'oid') } }
      }
    end

    def commits(pull) = Array(pull.dig('commits', 'nodes')).filter_map { |node| node['commit'] if node.is_a?(Hash) }

    def ci_started_at(pull)
      ThroughputStats.earliest_start(pull.dig('headCommit', 'nodes', 0, 'commit'))
    end
  end
end
