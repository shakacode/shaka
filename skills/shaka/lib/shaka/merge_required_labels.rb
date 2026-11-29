# frozen_string_literal: true

require 'time'
require 'uri'
require_relative 'merge_approval_label'

module Shaka
  # A required label is an approval of the most recent update to the PR's head branch.
  class MergeRequiredLabels
    SETTING = 'required_labels'
    DEFAULT = Defaults.fetch('merge', SETTING)
    REPOSITORY = %r{\A[\w-]+/(?!\.{1,2}\z)[\w.-]+\z}

    def initialize(github, labels = DEFAULT)
      @github = github
      @labels = labels
    end

    def verify_and_refresh!(pull)
      refuse_pending!(pending(pull))
      fresh = @github.snapshot
      verify_same_branch!(pull, fresh)
      refuse_pending!(@labels - present_labels(fresh))
      fresh
    end

    def handoff(pull)
      missing = pending(pull)
      missing.empty? ? {} : { 'requiredLabelsPending' => missing }
    rescue Error => e
      { 'requiredLabelsPending' => @labels, 'requiredLabelsUnavailable' => e.message }
    end

    private

    def verify_same_branch!(before, after)
      keys = %w[headRefOid headRefName headRepository baseRefName]
      return if before.values_at(*keys) == after.values_at(*keys)

      raise Error, 'PR head or base changed while verifying required labels.'
    end

    def refuse_pending!(missing)
      return if missing.empty?

      raise Error, "Waiting for required labels (merge.#{SETTING}): #{missing.join(', ')}. " \
                   'A person with write access adds each label after the current head was pushed.'
    end

    def pending(pull)
      return [] if @labels.empty?

      present = present_labels(pull)
      return @labels if present.empty?

      approved = approved_labels(pull, present)
      @labels - approved
    rescue Error => e
      raise Error, "Cannot verify required labels (#{@labels.join(', ')}): #{e.message}"
    end

    def present_labels(pull)
      names = MergeHold.new.names(pull).map(&:downcase)
      @labels.select { |label| names.include?(label.downcase) }
    end

    def approved_labels(pull, present)
      latest = label_changes
      pushed_at = head_updated_at(pull)
      writers = PublicComments::Writers.new(@github)
      present.select do |label|
        actor = approver(latest[label.downcase], pushed_at)
        actor && MergeApprovalLabel::WRITER_PERMISSIONS.include?(writers.permissions([actor])[actor])
      end
    end

    def approver(event, pushed_at)
      return unless event && event['event'] == 'labeled'

      added_at = timestamp(event['created_at'])
      Hash.try_convert(event['actor'])&.fetch('login', nil) if added_at && added_at > pushed_at
    end

    def label_changes
      list = PublicComments::BoundedList.new(@github, max_pages: 10, label: 'PR event list')
      events = list.call("repos/#{@github.repository}/issues/#{@github.number}/events")
      events.each_with_object({}) do |event, latest|
        next unless MergeApprovalLabel::LABEL_CHANGES.include?(event['event'])

        latest[label_name(event)] = event
      end
    end

    def label_name(event)
      name = Hash.try_convert(event['label'])&.fetch('name', nil)
      raise Error, 'GitHub listed a label change it did not name.' unless name.is_a?(String) && !name.strip.empty?

      name.downcase
    end

    # Use GitHub's branch activity timestamp. A commit's author or committer can set its date.
    # Inspect only the latest event so a push back to a previously approved SHA also needs approval.
    def head_updated_at(pull)
      repository, ref = head_source(pull)
      query = URI.encode_www_form(ref:, direction: 'desc', per_page: 1)
      event = @github.api_list("repos/#{repository}/activity?#{query}").first
      time = timestamp(event['timestamp']) if head_activity?(event, ref, pull['headRefOid'])
      return time if time

      raise Error, 'GitHub did not return branch activity for the current PR head. Retry after it appears.'
    end

    def head_activity?(event, ref, sha)
      event.is_a?(Hash) && event.values_at('ref', 'after') == [ref, sha]
    end

    def head_source(pull)
      repository = Hash.try_convert(pull['headRepository'])&.fetch('nameWithOwner', nil)
      branch = pull['headRefName']
      unless repository.is_a?(String) && repository.match?(REPOSITORY) && branch.is_a?(String) && !branch.empty?
        raise Error, 'GitHub did not name the PR head repository and branch.'
      end

      [repository, "refs/heads/#{branch}"]
    end

    def timestamp(value)
      Time.iso8601(value) if value.is_a?(String)
    rescue ArgumentError
      nil
    end
  end
end
