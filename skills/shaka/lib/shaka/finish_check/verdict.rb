# frozen_string_literal: true

require_relative '../post_implementation/evidence'
require_relative '../publication/managed_region'
require_relative '../handoff/wip_note'

module Shaka
  class FinishCheck
    # Decides one PR's shaka/evidence status from data already read; FinishCheck extends it.
    module Verdict
      # The first skip line's reason that has a letter or digit; invisible characters alone are no reason.
      # Only a visible line counts, so an example in an HTML comment, such as a PR template's, or in a
      # code fence never skips.
      def skip_reason(body)
        visible_lines(body).join("\n").scan(OVERRIDE).flatten.find { it.match?(/[\p{L}\p{N}]/) }
      end

      # The body's lines outside HTML comments and code fences. A line that opens, closes, or holds a
      # comment counts as hidden too.
      def visible_lines(body)
        closer = nil
        body.each_line(chomp: true).reject do |line|
          if closer
            closer = nil if closes?(line, closer)
            next true
          end
          closer = opener(line)
          closer || line.include?('<!--')
        end
      end

      # What ends the block this line opens: a code fence's marker, or an unclosed comment's `-->`.
      def opener(line)
        line[/\A {0,3}(```|~~~)/, 1] || ('-->' if line.include?('<!--') && !line.include?('-->'))
      end

      def closes?(line, closer) = closer == '-->' ? line.include?(closer) : line.match?(/\A {0,3}#{closer}/)

      # A PR a Shaka task still owns, shown by WIP Details, resumes that task; a finish would refuse it.
      def finish_prompt(url, body = '')
        Handoff::WipNote.extract(body) ? "/shaka #{url}" : "/shaka Finish #{url}"
      end

      # The status for one PR head. `attested` is the newest counted checkpoint's head and state, or nil.
      def decide(pull, attested:, exempt: [])
        without_finish(pull, exempt) || finished(pull, attested)
      end

      # Success for an exempt author or a same-repository skip line, which need no checkpoint read; otherwise nil.
      def without_finish(pull, exempt)
        override = skip_reason(pull.body)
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
        items = "#{missing.join(' and ')} for #{pull.head[0, 7]}."
        note = skip_reason(pull.body) ? ' Skip line ignored for this PR.' : ''
        failure(items, note, pull).merge('missing' => missing)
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

      # Keeps every missing item and a prompt in the status, shortening the note first and falling back to a
      # prompt without the URL when the items need the room; `detail` keeps the whole text for the run summary.
      def failure(items, note, pull)
        full = " Run #{finish_prompt(pull.url, pull.body)}"
        short = Handoff::WipNote.extract(pull.body) ? ' Resume its Shaka task.' : ' Run /shaka Finish on this PR.'
        prompt = items.length + full.length <= DESCRIPTION_LIMIT ? full : short
        message = "#{items}#{note}"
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
