# frozen_string_literal: true

require_relative '../branch_head'
require_relative 'ledger'

module Shaka
  # What a maintainer needs at a refused start: why GitHub can still show an older head while a fix waits here.
  module LocalReviewCapStatus
    private

    def cap_status(error)
      return {} unless error.is_a?(LocalReviewLedger::RoundCap)

      { 'local_revision' => head, 'published_revision' => published_revision, 'starts_used' => error.starts,
        'lifetime_starts' => error.lifetime, 'restart_reason' => error.restart_reason,
        'starts_limit' => error.limit, 'next_blocker' => next_blocker(error) }.compact
    end

    # Reads origin now; a detached checkout or an unreadable remote leaves the head unknown.
    def published_revision
      branch = BranchHead.new(root:).check
      return 'UNKNOWN' if branch['state'] == 'unreadable'

      branch['live'] || 'none'
    rescue Shaka::Error, SystemCallError
      'UNKNOWN'
    end

    def next_blocker(error)
      wanted = error.limit ? 'a higher total' : 'a higher review.local_max_rounds or a task total'
      "This review of #{head} needs #{wanted} authorized by the maintainer."
    end
  end
end
