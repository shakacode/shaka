# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/deferred_rendering'
require_relative '../publication/publishing'
require_relative '../publication/rendered_prose'
require_relative '../publication/stored_rendering'
require_relative '../walkthrough/notes'

module Shaka
  # When GitHub refuses its Markdown renderer, as Claude Code cloud sessions do, a walkthrough is
  # created as a pending review, which only its author can see. The rendering GitHub stores for its
  # body and notes is checked, and the review is submitted only when every check passes; otherwise
  # it is deleted, so nothing reaches the pull request.
  module WalkthroughPending
    CHECKED_PENDING = 'checked on a pending review before submitting it, because GitHub refused its Markdown renderer'

    # Lists a review's inline comments with the rendering GitHub stores for each.
    FullBodies = Struct.new(:github) do
      def api_list(path) = github.api(path, expected: Array, headers: [DeferredRendering::FULL])
    end

    private

    # The created review and, when its rendering was checked while pending, a note saying so. Yields the
    # rendering of the body and notes, joined, for the prose limits.
    def created_walkthrough(head, body, notes, &)
      rendered = rendered_texts([body, *notes.map { |note| note['body'] }])
      return [pending_walkthrough(head, body, notes, &), CHECKED_PENDING] unless rendered

      yield rendered.join("\n")
      [create_walkthrough(head, body, notes), nil]
    end

    # GitHub's rendering of each text, or nil when the renderer is refused and the stored rendering is checked instead.
    def rendered_texts(texts)
      texts.map { |text| verify_rendering(text) }
    rescue DeferredRendering::Refused
      nil
    end

    # Yields the stored rendering of the body and notes, joined, for the prose limits. The head is read
    # again just before submission, so a walkthrough for a commit the PR has moved past is deleted, not published.
    def pending_walkthrough(head, body, notes)
      id = pending_id(create_walkthrough(head, body, notes, submit: false))
      begin
        yield stored_texts(id, head, body, notes).join("\n")
        verify_head(head)
      rescue StandardError => e # any failure before submission, not only a check's, deletes the pending review
        discard_pending(id, e)
      end
      submit_pending(id)
    end

    def pending_id(pending)
      id = pending['id'] if pending.is_a?(Hash)
      return id if id.is_a?(Integer) && id.positive?

      raise Error, 'GitHub created a pending walkthrough review without a usable ID; delete it on the pull request.'
    end

    # A lost answer may hide a submission that landed, so the review is left for the person to inspect.
    def submit_pending(id)
      api("#{reviews_path}/#{id}/events", method: 'POST', fields: { event: 'COMMENT' })
    rescue Error => e
      raise Error, "#{e.message} Review #{id} passed its checks but may still be pending; inspect the pull request " \
                   'and submit or delete it before retrying.'
    end

    def stored_texts(id, head, body, notes)
      review = api("#{reviews_path}/#{id}", headers: [DeferredRendering::FULL])
      unless review.values_at('state', 'commit_id') == ['PENDING', head] && kept?(review['body'], body)
        raise Error, 'The pending walkthrough review did not keep its commit or body.'
      end

      [checked_stored(body, review['body_html']), *stored_notes(id, notes)]
    end

    # Each note's stored rendering. Each stored note answers one note, so two notes with the same text
    # in one file are both checked.
    def stored_notes(id, notes)
      return [] if notes.empty?

      stored = Walkthrough::Notes.stored(FullBodies.new(self), "#{reviews_path}/#{id}")
      unless stored.size == notes.size
        raise Error, "The pending walkthrough review did not keep its #{notes.size} notes."
      end

      notes.map { |note| checked_stored(note['body'], take_note(stored, note)['body_html']) }
    end

    def take_note(stored, note)
      index = stored.index { |comment| comment['path'] == note['path'] && kept?(comment['body'], note['body']) }
      raise Error, "The pending walkthrough review lost #{Walkthrough::Notes.location(note)}." unless index

      stored.delete_at(index)
    end

    def kept?(stored, text) = [text, Publishing.as_stored(text)].include?(stored)

    def checked_stored(source, html)
      raise Error, 'GitHub returned no stored rendering to check.' unless html.is_a?(String)

      normalized = StoredRendering.normalize(html, source)
      RenderedProse.tables!(source, normalized)
      stored_escapes!(normalized)
      normalized
    end

    def discard_pending(id, error)
      begin
        api("#{reviews_path}/#{id}", method: 'DELETE')
      rescue Error => e
        raise Error, "#{error.message} Deleting pending review #{id} failed (#{e.message}); only you can see it, " \
                     'and GitHub allows one pending review per person, so delete it on the pull request.'
      end
      raise Error, "#{error.message} The pending review was deleted; nothing was published."
    end
  end
end
