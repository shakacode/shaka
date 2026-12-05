# frozen_string_literal: true

module Shaka
  module PrRecordReport
    # Lists each open claim with the pull request that left it, so a maintainer can choose which to follow up.
    module Markdown
      module_function

      def call(report)
        groups = report['records'].group_by { |record| kind(record['not_verified']) }
        claims, proved, unknown = %i[claim proved unknown].map { |key| groups.fetch(key, []) }
        [heading(report, claims.size, proved.size, unknown.size), list(claims),
         unreadable(unknown)].compact.join("\n\n")
      end

      def list(claims)
        claims.map { |record| claim(record) }.join("\n") unless claims.empty?
      end

      def kind(value)
        return :proved if value.nil?

        value == NotVerified::UNKNOWN ? :unknown : :claim
      end

      def heading(report, claims, proved, unknown)
        "## Not verified in #{report['repository']}, #{report['since']} to #{report['until'] || 'now'}\n\n" \
          "Of #{report['merged_pull_requests']} merged pull requests, #{claims} left a claim unproven, " \
          "#{proved} proved every claim, #{unknown} had no Verification section Shaka published (UNKNOWN), " \
          "and #{report['forks_skipped']} came from forks and were skipped.#{truncated(report)} " \
          'Each claim is quoted from its description; a later change may already have proved it.'
      end

      def truncated(report)
        " The search stopped at the --limit of #{report['limit']}; raise it to include more." if report['truncated']
      end

      def claim(record)
        "- [##{record['number']}](#{record['url']}), merged #{record['merged_at'][0, 10]}: #{record['not_verified']}"
      end

      def unreadable(records)
        return if records.empty?

        "UNKNOWN: #{records.map { |record| "[##{record['number']}](#{record['url']})" }.join(', ')}"
      end
    end
  end
end
