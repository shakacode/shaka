# frozen_string_literal: true

require_relative 'merge_approval_label'
require_relative 'public_comments/writers'

module Shaka
  # A task's QA requirement is a keyed PR comment from a repository writer.
  # The comment records the requirement before handoff and survives later heads and resumes.
  module TaskQa
    KEY = 'qa-required'
    MARK = "<!-- shaka:reply:#{KEY} -->".freeze
    DEFAULT_APPROVAL = 'qa-approved'

    def self.required?(github)
      authors = github.issue_comments.filter_map { |comment| marker_author(comment) }
      return false if authors.empty?

      permissions = PublicComments::Writers.new(github).permissions(authors, rest_only: true).values
      return true if permissions.intersect?(MergeApprovalLabel::WRITER_PERMISSIONS)
      raise Error, 'GitHub could not verify who recorded this task’s QA.' if permissions.include?('unavailable')

      false
    end

    def self.marker_author(comment)
      return unless comment['body'].to_s.lines.first&.strip == MARK

      comment.dig('user', 'login')
    end
    private_class_method :marker_author
  end
end
