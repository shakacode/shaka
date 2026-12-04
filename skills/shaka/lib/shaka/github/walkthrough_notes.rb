# frozen_string_literal: true

require 'uri'
require_relative '../error'
require_relative '../graphql_refusal'
require_relative '../pending_review'
require_relative '../public_comments/bounded_list'
require_relative '../walkthrough/notes'

module Shaka
  # Posts a walkthrough review with its inline notes and confirms GitHub kept every note.
  module WalkthroughNotePosting
    RESOLUTION_QUERY = <<~GRAPHQL
      query($owner: String!, $name: String!, $number: Int!) {
        repository(owner: $owner, name: $name) {
          pullRequest(number: $number) {
            baseRefName
            baseRef { refUpdateRule { requiresConversationResolution } }
          }
        }
      }
    GRAPHQL

    private

    # GitHub refuses the whole review when one note's lines are outside the diff, so nothing is posted.
    # Without `submit`, the review stays pending, visible only to this account, until it is submitted.
    def create_walkthrough(head, body, notes, submit: true)
      fields = { commit_id: head, body: body }
      fields = { event: 'COMMENT' }.merge(fields) if submit
      return post_review(fields) if notes.empty?

      refuse_blocking_notes
      post_with_notes(fields, notes)
    end

    def post_review(fields)
      api(reviews_path, method: 'POST', fields:)
    rescue Error
      refuse_pending_review
      raise
    end

    def post_with_notes(fields, notes)
      api(reviews_path, method: 'POST', fields: fields.merge(comments: notes))
    rescue Error => e
      refuse_pending_review
      raise Error, "#{e.message} GitHub refuses the whole review when a note sits on lines the diff " \
                   "does not show; check #{notes.map { |note| Walkthrough::Notes.location(note) }.join(', ')}."
    end

    # GitHub allows one pending review per person, so this account's unsubmitted review refuses the
    # walkthrough. Looking only after a refusal keeps a normal publication to its usual requests.
    def refuse_pending_review
      raise Error, PendingReview::MESSAGE if pending_review?
    end

    # A failed lookup leaves GitHub's own refusal as the report.
    def pending_review?
      reviews = PublicComments::BoundedList.new(self, max_pages: 5, label: 'Review listing').call(reviews_path)
      !PendingReview.find(reviews, viewer).nil?
    rescue Error
      false
    end

    # The current notes stay open until a newer walkthrough, so they would block such a merge.
    def refuse_blocking_notes
      branch, classic = classic_resolution
      return unless classic || branch_rules(branch).any? { |rule| resolution_rule?(rule) }

      raise Error, "#{branch} requires conversation resolution before merging; publish the walkthrough without notes."
    end

    # The base branch and whether its classic protection requires conversation resolution.
    def classic_resolution
      owner, name = @repository.split('/')
      pull = graphql(RESOLUTION_QUERY, { owner:, name:, number: @number }).dig('repository', 'pullRequest')
      [base_branch(pull.is_a?(Hash) ? pull['baseRefName'] : nil),
       pull.dig('baseRef', 'refUpdateRule', 'requiresConversationResolution')]
    rescue GraphqlRefused
      branch = base_branch(api(pull_path).dig('base', 'ref'))
      [branch, rest_classic_resolution(branch)]
    end

    def base_branch(name)
      name.is_a?(String) ? name : raise(Error, 'GitHub did not report the pull request base branch.')
    end

    # Over REST, only an account that administers the repository can read classic protection's
    # settings, so a classic rule that cannot be read refuses the notes rather than counting as off.
    # A field GitHub leaves out counts as unreadable, never as off.
    def rest_classic_resolution(branch)
      path = "repos/#{@repository}/branches/#{URI.encode_uri_component(branch)}"
      branch_data = api(path)
      return false if branch_data['protected'] == false

      classic = boolean!(branch_data.dig('protection', 'enabled'))
      classic && boolean!(api("#{path}/protection").dig('required_conversation_resolution', 'enabled'))
    rescue Error
      raise Error, "GitHub would not show whether #{branch} requires conversation resolution; " \
                   'publish the walkthrough without notes.'
    end

    def boolean!(value) = [true, false].include?(value) ? value : raise(Error, 'GitHub left out a protection setting.')

    def resolution_rule?(rule)
      rule.is_a?(Hash) && rule['type'] == 'pull_request' &&
        rule.dig('parameters', 'required_review_thread_resolution') == true
    end

    def verify_notes(id, notes)
      return if notes.empty?

      stored = Walkthrough::Notes.stored(self, "#{reviews_path}/#{id}").map { |note| note.values_at('path', 'body') }
      return if stored.sort == notes.map { |note| note.values_at('path', 'body') }.sort

      raise Error, "Published walkthrough review #{id} did not keep its #{notes.size} notes."
    end
  end
end
