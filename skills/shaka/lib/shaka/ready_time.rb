# frozen_string_literal: true

require 'time'
require_relative 'error'
require_relative 'ci_review_wait'
require_relative 'required_checks'
require_relative 'publication/throughput_stats'

module Shaka
  # Reads when the current head's gate turned green, so a description update records it without a running watch.
  module ReadyTime
    module_function

    # Nil until trusted settings say which checks and reviews make up the gate. A task override may only raise the wait.
    def gate(config, override: nil)
      return unless config

      review = config.review
      { jobs: Array(review['ci_review_jobs']),
        wait: CiReviewWait.effective(seam: review['ci_review_wait'], override:),
        seam_required_checks: config.merge['required_checks'] }
    end

    # The time is a side record, so a failed read leaves it for the next update and publication continues.
    def attach(timeline, github, gate, head:)
      return timeline unless gate

      rows = before_merge(github.check_times(head), timeline['merged'])
      ready = ThroughputStats.ready_at(rows, required: required_names(github, gate),
                                             review_jobs: gate[:jobs], wait: gate[:wait])
      ready ? timeline.merge('ready_at' => ready) : timeline
    rescue Error
      timeline
    end

    # A check rerun after the merge cannot say when the pull request became ready.
    def before_merge(rows, merged_at)
      return rows unless merged_at

      Array(rows).reject { |row| row.is_a?(Hash) && completed_after?(row['completedAt'], merged_at) }
    end

    def completed_after?(value, cutoff)
      value.is_a?(String) && Time.iso8601(value) > cutoff
    rescue ArgumentError
      false
    end

    def required_names(github, gate)
      checks = RequiredChecks.new(github, seam_names: gate[:seam_required_checks]).call.fetch('checks')
      checks.filter_map { |row| row['name'] if row.is_a?(Hash) }
    end
  end
end
