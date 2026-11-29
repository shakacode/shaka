# frozen_string_literal: true

module Shaka
  class Doctor
    # One answered question, in the shape the report renders.
    module Check
      SANDBOX_ERROR = /operation not permitted|permission denied/i

      def check(name, status, summary, guidance: nil)
        { name: name, status: status, summary: summary, guidance: guidance }
      end

      def first_line(text) = text.to_s.lines.first.to_s.strip

      def sandbox_blocked?(text) = text.to_s.match?(SANDBOX_ERROR)

      def sandbox_guidance(tool, config)
        "A terminal sandbox or file permissions may be blocking #{tool} or #{config}. " \
          'Run outside the sandbox or allow access, then rerun doctor.'
      end

      def render(item)
        lines = ["[#{item.fetch(:status).upcase}] #{item.fetch(:name)} — #{item.fetch(:summary)}"]
        lines << "    Next: #{item[:guidance]}" if item[:guidance]
        lines.join("\n")
      end
    end
  end
end
