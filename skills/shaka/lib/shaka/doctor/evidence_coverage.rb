# frozen_string_literal: true

require 'json'
require 'uri'
require_relative 'check'
require_relative '../github/required_check_rules'

module Shaka
  class Doctor
    # Actions registers workflows on the default branch. Protection applies to the selected PR base.
    class EvidenceCoverage
      include Check
      include GitHub::RequiredCheckRules

      GUIDE = 'https://github.com/shakacode/shaka/blob/main/docs/settings.md#require-a-shaka-checkpoint-before-merge'
      PATH = '.github/workflows/shaka-evidence.yml'
      FIELDS = 'name refUpdateRule { requiredStatusCheckContexts }'
      CONTEXT = 'shaka/evidence'

      def initialize(run, base: nil)
        @run = run
        @base = base
      end

      def call
        workflow = workflow_state
        branch = target
        name = branch&.fetch('name', nil) || @base || 'default branch'
        status = required_status(branch)
        severity, guidance = advice(workflow, status)
        check('Evidence coverage', severity, "#{name}: #{PATH} #{workflow}, #{CONTEXT} #{status}", guidance:)
      end

      def advice(workflow, status)
        return ['degraded', "Check Actions and branch rule read access, then rerun doctor. #{GUIDE}"] if
          [workflow, status].include?('unknown')

        queue = "Keep #{CONTEXT} optional on merge queues. #{GUIDE}"
        return ['healthy', queue] if workflow == 'active' && status == 'required from GitHub Actions'
        return ['degraded', "Check the required status source and workflow in Actions. #{queue}"] if
          status.start_with?('required')

        severity = workflow == 'absent' && status == 'optional' ? 'healthy' : 'degraded'
        [severity, "To opt in, follow the setup guide. #{queue}"]
      end

      private

      def read(*args)
        out, error, ok = @run.call(['gh', 'api', *args])
        return [] if !ok && args.first.include?('/rules/branches/') && "#{out}#{error}".match?(PLAN_WITHOUT_RULESETS)

        JSON.parse(out) if ok
      rescue JSON::ParserError
        nil
      end

      def workflow_state
        data = read('repos/{owner}/{repo}/actions/workflows?per_page=100')
        return 'unknown' unless data.is_a?(Hash) && data['workflows'].is_a?(Array)

        registered(data['workflows'], data['total_count'])
      end

      def registered(rows, count)
        return 'unknown' unless rows.all? { it.is_a?(Hash) && it['path'].is_a?(String) }

        found = rows.find { it['path'] == PATH }
        return found['state'] || 'unknown' if found

        rows.size == count ? 'absent' : 'unknown'
      end

      def target_args
        ref = @base ? 'ref(qualifiedName:$ref)' : 'defaultBranchRef'
        variable = ', $ref:String!' if @base
        query = "query($owner:String!, $name:String!#{variable}) { repository(owner:$owner,name:$name) " \
                "{ target: #{ref} { #{FIELDS} } } }"
        args = ['graphql', '-F', 'owner={owner}', '-F', 'name={repo}', '-f', "query=#{query}"]
        args.push('-f', "ref=refs/heads/#{@base}") if @base
        args
      end

      def target
        result = read(*target_args)
        return unless result.is_a?(Hash) && !result['errors']

        branch = result.dig('data', 'repository', 'target')
        branch if branch.is_a?(Hash)
      rescue TypeError
        nil
      end

      def classic_checks(branch)
        return unless branch.key?('refUpdateRule')

        rule = branch['refUpdateRule']
        return [] if rule.nil?

        checks = rule['requiredStatusCheckContexts'] if rule.is_a?(Hash)
        checks if checks.is_a?(Array) && checks.all? { readable_context?(it) }
      end

      def bindings(rules)
        rules.grep(Hash).select { it['type'] == 'required_status_checks' }
             .flat_map { it.dig('parameters', 'required_status_checks') }
             .filter_map { it['integration_id'] if it['context'] == CONTEXT }
      end

      def source_status(sources)
        actions = read('apps/github-actions') if sources.any?
        return 'required (source unknown)' unless actions.is_a?(Hash) && actions['id'].is_a?(Integer)
        return 'required from another app' unless sources.uniq == [actions['id']]

        'required from GitHub Actions'
      end

      def required_status(branch)
        return 'unknown' unless branch.is_a?(Hash) && branch['name'].is_a?(String)

        classic = classic_checks(branch)
        return 'unknown' unless classic
        return 'required (source unknown)' if classic.include?(CONTEXT)

        applied_status(branch['name'])
      rescue Shaka::Error, TypeError
        'unknown'
      end

      def applied_status(name)
        path = "repos/{owner}/{repo}/rules/branches/#{URI.encode_uri_component(name)}"
        rules = complete_rules(read("#{path}?per_page=#{RULES_PAGE}"))
        return 'optional' unless status_check_contexts(rules).include?(CONTEXT)

        return 'required on a merge queue' if rules.grep(Hash).any? { it['type'] == 'merge_queue' }

        source_status(bindings(rules))
      end
    end
  end
end
