# frozen_string_literal: true

require_relative '../post_implementation/evidence'
require_relative '../publication/managed_region'

module Shaka
  class FinishCheck
    # Decides one PR's shaka/evidence status from data already read; FinishCheck extends it.
    module Verdict
      def finish_prompt(url) = "/shaka Finish #{url}"

      # The status for one PR head. `attested` is the newest counted checkpoint's head and state, or nil.
      def decide(pull, attested:, exempt: DEFAULT_EXEMPT)
        without_finish(pull, exempt) || finished(pull, attested)
      end

      # Success for an exempt author or a same-repository skip line, which need no checkpoint read; otherwise nil.
      def without_finish(pull, exempt)
        override = pull.body[OVERRIDE, 1]
        if exempt.any? { it.casecmp?(pull.author) }
          status('success', "Exempt: opened by #{pull.author}.", 'exempt')
        elsif override && pull.same_repository
          status('success', "Skipped: #{override}", 'override')
        end
      end

      # Success when a counted checkpoint covers the head and the description region exists; otherwise failure.
      def finished(pull, attested)
        missing = missing(pull, attested)
        return status('success', "Shaka finished #{pull.head[0, 7]}.", 'finished') if missing.empty?

        # What is missing comes first, so shortening for the status cuts the note, never the items.
        note = pull.body.match?(OVERRIDE) ? ' Skip line ignored: the author cannot write here.' : ''
        failure("#{missing.join(' and ')} for #{pull.head[0, 7]}.#{note}", pull.url).merge('missing' => missing)
      end

      private

      def missing(pull, attested)
        checkpoint = if attested.nil? then 'No checkpoint'
                     elsif attested['head'] != pull.head then "Stale checkpoint from #{attested['head'][0, 7]}"
                     elsif !PostImplementationEvidence::PASSING.include?(attested['state'])
                       "Checkpoint #{attested['state'].tr('_', ' ')}"
                     end
        return [checkpoint].compact if Publishing.managed_region(pull.body)

        checkpoint ? [checkpoint, 'no Shaka description'] : ['No Shaka description']
      end

      # Shortens the reason, never the prompt that fixes it; `detail` keeps the whole text for the run summary.
      def failure(message, url)
        full = " Run #{finish_prompt(url)}"
        # A long repository name would leave too little room for the reason; the run summary keeps the URL.
        prompt = full.length > DESCRIPTION_LIMIT - 40 ? ' Run /shaka Finish on this PR.' : full
        room = DESCRIPTION_LIMIT - prompt.length
        reason = message.length > room ? "#{message[0, room - 1]}…" : message
        status('failure', "#{reason}#{prompt}", 'missing').merge('detail' => "#{message}#{full}")
      end

      def status(state, description, basis)
        { 'state' => state, 'description' => description[0, DESCRIPTION_LIMIT], 'basis' => basis }
      end
    end
  end
end
