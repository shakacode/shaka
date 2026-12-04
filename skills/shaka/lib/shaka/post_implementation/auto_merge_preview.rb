# frozen_string_literal: true

require_relative '../error'
require_relative '../merge_hold'
require_relative '../merge_limits'
require_relative '../post_implementation_report'

module Shaka
  # Shows additional reasons Auto would hold a ready PR when the repository uses Ask.
  module AutoMergePreview
    module_function

    def line(seam, pull, verdict: nil)
      return unless seam&.merge&.fetch('preference') == 'ask'

      reasons = [label_hold(seam, pull), limits_hold(seam, pull), verdict_hold(verdict)].compact
      return if reasons.empty?

      reasons.map { |reason| "- #{reason}." }.join("\n")
    end

    def verdict_hold(verdict)
      "The verification verdict is #{verdict}" if
        PostImplementationReport::STOPS_AGENT_MERGE.include?(verdict)
    end

    def label_hold(seam, pull)
      hold = MergeHold.from(seam)
      label = hold.label(hold.names(pull))
      return unless label

      ticks = '`' * (label.scan(/`+/).map(&:length).max.to_i + 1)
      label = " #{label} " if ticks.size > 1
      "This PR has the hold label #{ticks}#{label}#{ticks}"
    rescue Error
      'Shaka could not read its labels from GitHub'
    end

    def limits_hold(seam, pull)
      exceeded = MergeLimits.new(seam.merge.fetch('limits')).exceeded(pull)
      "This PR exceeds `merge.limits` (#{exceeded.join(', ')})" unless exceeded.empty?
    rescue Error
      'Shaka could not read its size from GitHub'
    end
  end
end
