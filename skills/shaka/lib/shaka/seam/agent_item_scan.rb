# frozen_string_literal: true

module Shaka
  class Seam
    # Scans the block list under `local_review_agents:`, one [first, last] line range per item.
    # Comment lines and blanks belong to the item they sit inside; anything else ends the list.
    class AgentItemScan
      def initialize(lines, start)
        @lines = lines
        @start = start
        @items = []
        @indent = nil
        @current = nil
      end

      def run
        @lines.each_with_index { |line, number| break if scan_line(line, number) == :break }
        @items
      end

      private

      def scan_line(line, number)
        return if skipped?(line, number)
        return track_head(line, number) if line.match?(/\A\s*-\s*/)
        return extend_current(number) if @current && deeper?(line)

        :break
      end

      def skipped?(line, number)
        number <= @start || line.strip.empty? || line.lstrip.start_with?('#')
      end

      def track_head(line, number)
        @indent ||= line[/\A\s*/].length
        return :break if line[/\A\s*/].length != @indent

        @current = [number, number]
        @items << @current
        nil
      end

      def extend_current(number)
        @current[1] = number
        nil
      end

      def deeper?(line) = line[/\A\s*/].length > @indent
    end
  end
end
