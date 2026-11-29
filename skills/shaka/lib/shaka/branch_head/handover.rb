# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/text'
require_relative 'ownership'
require_relative 'release_report'

module Shaka
  class BranchHead
    # Posts the release and pickup comments that move an unfinished PR from one owner to the next. Each names the
    # deciding comment it was made against and is confirmed by reading the PR again, so a write that did not count
    # says so on the PR and in the result. The owner tag identifies the chat, not the checkout.
    class Handover
      RELEASED = 'Released. End this task, and report the release link and any local work left behind.'
      LOST = 'The pickup did not count: another came first, or this account cannot override. Leave the branch ' \
             'and PR alone and tell the user who owns it.'
      UNSEEN = 'GitHub does not list the comment yet, so whether it counted is unknown. Run `handover status` ' \
               'before anything else.'

      def initialize(ownership, content)
        @ownership = ownership
        @content = content
        @tag = owner_tag
      end

      def release(pull, maintainer:)
        before = @ownership.state
        refuse_release(before, maintainer)
        refuse_unless_maintainer if maintainer
        rows = ReleaseReport.new(pull, @content).rows(maintainer, @tag)
        comment = post('Released this PR for pickup.', rows, mark(before, 'release', maintainer, pull['head']))
        uncounted(comment, 'This release did not take effect.') unless took?(settled(comment), comment)
        { 'state' => 'released', 'release' => comment['html_url'], 'guidance' => RELEASED }
      end

      # The first pickup GitHub stores after the latest release wins. Retrying with the winning tag finishes it.
      def pickup(override: false)
        before = @ownership.state
        return picked_up(before['url']) if holds?(before)
        unless override || before['released']
          raise Error, 'The PR is not released. Ask its owner to release it, or pass --override once a maintainer ' \
                       'confirms the task is abandoned.'
        end

        refuse_unless_maintainer if override
        lead = override ? 'Took over this PR as a maintainer override.' : 'Picked up this PR.'
        claim(post(lead, { 'New owner' => "`#{@tag}`" }, mark(before, 'pickup', override)))
      end

      private

      # A pickup that counted but was already followed by an override still lost; only one that did not count is
      # marked so on the PR.
      def claim(comment)
        after = settled(comment)
        counted = took?(after, comment)
        return picked_up(comment['html_url']) if counted && holds?(after)

        void(comment, 'This pickup did not take effect.') unless counted
        { 'state' => 'lost', 'owner' => after['owner'], 'winner' => after['url'], 'guidance' => LOST }
      end

      def uncounted(comment, note)
        void(comment, note)
        raise Error, 'The release did not take effect: the PR changed hands first, or this account cannot release it.'
      end

      # A maintainer action from an account without the role would only post a comment that never counts.
      def refuse_unless_maintainer
        return if @ownership.maintainer?

        raise Error, 'This account lacks the maintain or admin role; ask a maintainer to run this.'
      end

      # The mark goes too, so a comment that did not count can never count later, even if the one that beat it is
      # deleted.
      def void(comment, note)
        @ownership.edit(comment['id'], "#{comment['body'].sub(Ownership::MARK, '').rstrip}\n\n_#{note}_")
      end

      def took?(after, comment) = after['applied'].include?(comment['id'])

      def holds?(state) = state['owner'] == @tag && !state['released']

      def picked_up(url) = { 'state' => 'picked_up', 'owner' => @tag, 'pickup' => url }

      def refuse_release(state, maintainer)
        raise Error, 'The PR is already released; nothing to release.' if state['released']
        return if maintainer || state['owner'].nil? || state['owner'] == @tag

        raise Error, "#{state['owner']} owns this PR; only that owner or a maintainer (--maintainer) can release it."
      end

      def mark(before, event, maintainer, head = nil)
        { 'event' => event, 'owner' => @tag, 'after' => before['id'], 'maintainer' => maintainer || nil,
          'head' => head }.compact
      end

      def post(lead, rows, mark) = @ownership.post(body(lead, rows, mark))

      def settled(comment) = @ownership.state_after(comment['id']) || raise(Error, "#{UNSEEN} #{comment['html_url']}")

      def body(lead, rows, mark)
        table = rows.map { |field, value| "| #{field} | #{PublicationText.table_cell(value)} |" }
        [PublicationText.identity(@content['identity']), "**#{lead}**",
         ['| Field | Value |', '| --- | --- |', *table].join("\n"), Ownership.mark(mark)].join("\n\n")
      end

      def owner_tag
        tag = @content['owner_tag']
        return tag if tag.is_a?(String) && tag.match?(Ownership::TAG) && tag != 'UNKNOWN'

        raise Error, 'owner_tag must be the WIP Details owner tag: letters, digits, _ or -, up to 40 characters.'
      end
    end
  end
end
