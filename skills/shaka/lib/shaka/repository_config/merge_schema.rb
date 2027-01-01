# frozen_string_literal: true

require_relative '../error'
require_relative '../attention'
require_relative '../auto_merged_label'
require_relative '../labels'
require_relative '../merge_approval_label'
require_relative '../merge_limits'
require_relative 'validation'

module Shaka
  class RepositoryConfig
    # Validates merge authority, size limits, the highest risk Auto merges, hold labels, and the checks that gate
    # merge in addition to GitHub's required checks.
    class MergeSchema
      include Validation

      REQUIRED_CHECKS = 'required_checks'
      HOLD_LABELS = 'hold_labels'
      REQUIRED_LABELS = 'required_labels'
      QA_TIMING = 'qa_timing'
      QA_TIMING_VALUES = %w[before_merge after_merge].freeze
      AUTO_MERGE = 'auto_merge_max_risk'
      # High risk never merges without a person, so it is not a value.
      AUTO_MERGE_VALUES = %w[low medium].freeze
      OPTIONAL = ['limits', AUTO_MERGE, REQUIRED_CHECKS, HOLD_LABELS, REQUIRED_LABELS, QA_TIMING].freeze

      def initialize(merge)
        @merge = merge
      end

      def validate
        mapping!(@merge, 'merge')
        reject_review_floor
        retired = %w[method release].find { |key| @merge.key?(key) }
        raise Error, "merge.#{retired} is no longer configurable; see skills/shaka/references/migration.md" if retired

        keys!(@merge, ['preference'], OPTIONAL, 'merge')
        enum!(@merge['preference'], %w[ask auto], 'merge.preference must be ask or auto')
        MergeLimits.validate!(@merge['limits']) if @merge.key?('limits')
        auto_merge!
        qa_timing!
        name_lists!
      end

      private

      def reject_review_floor
        return unless @merge.key?('auto_max_review_floor')

        raise Error, 'merge.auto_max_review_floor is no longer supported; use merge.auto_merge_max_risk and ' \
                     'move the paths its floors held into high_risk_areas or medium_risk_areas, then remove it'
      end

      def auto_merge!
        return unless @merge.key?(AUTO_MERGE)

        enum!(@merge[AUTO_MERGE], AUTO_MERGE_VALUES, 'merge.auto_merge_max_risk must be low or medium')
      end

      def qa_timing!
        return unless @merge.key?(QA_TIMING)

        enum!(@merge[QA_TIMING], QA_TIMING_VALUES, 'merge.qa_timing must be before_merge or after_merge')
        return unless @merge[QA_TIMING] == 'after_merge'

        held = Array.try_convert(@merge[HOLD_LABELS])&.find { |label| label.to_s.casecmp?(Labels::QA_REQUIRED) }
        return unless held

        raise Error, "merge.#{HOLD_LABELS} cannot include #{held.inspect} with merge.qa_timing: after_merge, " \
                     'because Shaka adds that label to every PR QA tests after the merge'
      end

      def name_lists!
        { REQUIRED_CHECKS => 'check names', HOLD_LABELS => 'label names' }.each do |key, noun|
          name_list!(@merge[key], "merge.#{key}", noun) if @merge.key?(key)
        end
        label_lists!
      end

      def label_lists!
        padded_labels!(HOLD_LABELS)
        required = @merge.fetch(REQUIRED_LABELS, [])
        return if required == []

        name_list!(required, "merge.#{REQUIRED_LABELS}", 'label names')
        padded_labels!(REQUIRED_LABELS)
        forbidden = reserved_labels
        conflict = required.find { |label| forbidden.include?(label.downcase) }
        return unless conflict

        raise Error, "merge.#{REQUIRED_LABELS} cannot require the hold or Shaka-managed label #{conflict.inspect}"
      end

      def reserved_labels
        hold_names = @merge.fetch(HOLD_LABELS, MergeHold::DEFAULT).map(&:downcase)
        if hold_names.include?(Attention::QA_LABEL)
          raise Error, "merge.#{HOLD_LABELS} conflicts with the required-label status #{Attention::QA_LABEL}"
        end

        [Labels::QA_REQUIRED, MergeApprovalLabel::NAME, AutoMergedLabel::NAME, Labels::FINISH,
         *Attention::QA_LABELS.values, *hold_names]
      end

      # A GitHub label name never starts or ends with a space, so a padded entry could never match.
      def padded_labels!(key)
        @merge.fetch(key, []).each_with_index do |label, index|
          next if label == label.strip

          raise Error, "merge.#{key}[#{index}] has spaces around #{label.inspect}; " \
                       'remove them, because a GitHub label name never has them and this entry would never match'
        end
      end
    end
  end
end
