# frozen_string_literal: true

module Shaka
  class Finish
    # Compares a reread plan with the plan the finish's evidence came from and names what to do before the next
    # publication. Only the finish's own push may move the head without starting over.
    module Reread
      module_function

      # `pushed` is the head `finish --push` reported; `drafted` is true when this finish published a blocked
      # checkpoint, which makes the PR a draft, since `before` was read.
      def decide(before, now, pushed: nil, drafted: false)
        own_push = now['head'] != before['head'] && !pushed.nil? && now['head'] == pushed
        draft_reason(before, now, drafted) || moved_reason(before, now, own_push, pushed) ||
          base_reason(before, now) || unchanged_reason(before, now, own_push)
      end

      # A draft the author made stops before anything else, so no refresh can save it into a later baseline.
      def draft_reason(before, now, drafted)
        return unless now['draft'] && !before['draft'] && !drafted

        action('stop', 'The PR became a draft, and no checkpoint of this finish made it one.')
      end

      def moved_reason(before, now, own_push, pushed)
        return action('restart', 'The PR was retargeted to another base.') if now['base'] != before['base']
        # GitHub can report a pushed branch a little late; publishing then would describe the old head.
        if pushed && now['head'] == before['head'] && pushed != before['head']
          return action('wait', 'GitHub does not report the pushed head yet; reread in a minute.')
        end

        action('restart', 'Someone else pushed to the PR.') if now['head'] != before['head'] && !own_push
      end

      # The checkpoint diffs against the merge base, so a reread must know it, and a base that moved matters only
      # when it moved the merge base. A saved plan without one is replaced once the merge base is known.
      def base_reason(before, now)
        return action('fetch_base', 'Fetch the head and base_head, then reread.') if now['merge_base'].nil?
        return if now['merge_base'] == before['merge_base']
        if before['merge_base'].nil? && now['base_head'] == before['base_head']
          return action('refresh', 'The merge base is now known; save this plan.')
        end

        action('restart', 'The base moved under the PR.')
      end

      def unchanged_reason(before, now, own_push)
        return action('refresh', 'The finish pushed fix commits; describe and check the new head.') if own_push
        if now.dig('hosted_checks', 'states') != before.dig('hosted_checks', 'states')
          return action('refresh', 'Only hosted check results changed.')
        end

        action('continue', 'Nothing that the evidence depends on changed.')
      end

      def action(name, reason) = { 'action' => name, 'reason' => reason }

      private_class_method :draft_reason, :moved_reason, :base_reason, :unchanged_reason, :action
    end
  end
end
