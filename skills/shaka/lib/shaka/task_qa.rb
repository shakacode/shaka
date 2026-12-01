# frozen_string_literal: true

require_relative 'attention'
require_relative 'defaults'
require_relative 'merge_approval_label'

module Shaka
  # GitHub records label changes independently of the editable pull request description.
  module TaskQa
    KEY = 'qa-required'
    DEFAULT_APPROVALS = Defaults.fetch('runtime', 'qa_approval_labels')

    def self.required?(github, snapshot: nil)
      if snapshot
        labels = MergeHold.new.names(snapshot)
        return true if labels.any? { |label| label.casecmp?(KEY) }
      end

      MergeApprovalLabel.latest_changes(github).key?(KEY)
    end

    # Without an authoritative hold policy, ordinary attention can still change its own labels.
    def self.manages_attention?(github, hold:)
      hold && !hold.label([Attention::QA_LABEL]) && required?(github)
    rescue Error
      false
    end
  end
end
