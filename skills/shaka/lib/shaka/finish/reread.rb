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
        moved_reason(before, now, own_push) || unchanged_reason(before, now, own_push, drafted)
      end

      def moved_reason(before, now, own_push)
        return action('restart', 'The PR was retargeted to another base.') if now['base'] != before['base']
        return action('restart', 'Someone else pushed to the PR.') if now['head'] != before['head'] && !own_push

        base_reason(before, now) unless now['base_head'] == before['base_head']
      end

      # A base that moved matters only when it moved the merge base the checkpoint diffs against.
      def base_reason(before, now)
        if [before, now].any? { |plan| plan['merge_base'].nil? }
          return action('fetch_base', 'The base moved; fetch head and base_head, then reread.')
        end

        action('restart', 'The base moved under the PR.') if now['merge_base'] != before['merge_base']
      end

      def unchanged_reason(before, now, own_push, drafted)
        if now['draft'] && !before['draft'] && !drafted
          return action('stop', 'The PR became a draft, and no checkpoint of this finish made it one.')
        end
        return action('refresh', 'The finish pushed fix commits; describe and check the new head.') if own_push
        if now.dig('hosted_checks', 'states') != before.dig('hosted_checks', 'states')
          return action('refresh', 'Only hosted check results changed.')
        end

        action('continue', 'Nothing that the evidence depends on changed.')
      end

      def action(name, reason) = { 'action' => name, 'reason' => reason }

      private_class_method :moved_reason, :base_reason, :unchanged_reason, :action
    end
  end
end
