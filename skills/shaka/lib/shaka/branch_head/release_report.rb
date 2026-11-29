# frozen_string_literal: true

require_relative '../publication/text'

module Shaka
  class BranchHead
    # What a release tells the next owner: the live head, its checks, the remaining work, and the unpushed work the
    # releasing agent found in its own checkout, or UNKNOWN when it could not look.
    class ReleaseReport
      PASSED = %w[SUCCESS NEUTRAL SKIPPED].freeze
      PENDING = ['', 'PENDING', 'EXPECTED', 'QUEUED', 'IN_PROGRESS', 'WAITING', 'REQUESTED'].freeze

      def initialize(pull, content)
        @pull = pull
        @content = content
      end

      def rows(maintainer, tag)
        { 'Head' => "`#{@pull['head']}`", 'Checks' => checks, 'Remaining work' => text('remaining'),
          'Unpushed work' => @content['unpushed'] ? text('unpushed') : 'UNKNOWN',
          'Released by' => "#{maintainer ? 'maintainer' : 'owner'} `#{tag}`" }
      end

      private

      def checks
        counts = Array(@pull['checks']).map { |check| result(check) }.tally
        return 'none reported' if counts.empty?

        %w[passed failed pending].filter_map { |kind| "#{counts[kind]} #{kind}" if counts[kind] }.join(', ')
      end

      def result(check)
        value = (check['conclusion'].to_s.empty? ? check['state'] : check['conclusion']).to_s.upcase
        return 'pending' if PENDING.include?(value)

        PASSED.include?(value) ? 'passed' : 'failed'
      end

      def text(field) = PublicationText.single_line(@content[field], field)
    end
  end
end
