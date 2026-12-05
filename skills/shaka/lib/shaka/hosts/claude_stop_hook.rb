# frozen_string_literal: true

require 'json'
require 'open3'
require 'rbconfig'

module Shaka
  # A Claude Code Stop hook. When the session's checkout is on a branch Shaka pushed and that branch has
  # an open PR, it runs `handoff` and, if work is owed, exits 2 so Claude Code sends the list back to the
  # agent instead of ending the turn. It reminds once per turn and fails open: any lookup it cannot
  # finish lets the turn end.
  class ClaudeStopHook
    ALLOW = 0
    BLOCK = 2
    HELPER = File.expand_path('../../../scripts/shaka.rb', __dir__)
    PULL = %r{\Ahttps://[^/]+/([^/]+/[^/]+)/pull/(\d+)\z}
    SHA = /\A\h{40}\z/

    # Commands run with the hook's own Ruby, git, and gh; a failure returns nil.
    Runner = lambda do |*command, chdir:|
      output, status = Open3.capture2(*command, chdir:, err: File::NULL)
      # handoff exits 2 when work is owed and still prints its report.
      # A hook process may have no UTF-8 locale, and handoff's report is UTF-8.
      output.force_encoding(Encoding::UTF_8).scrub if status.success? ||
                                                      (command.include?(HELPER) && status.exitstatus == BLOCK)
    rescue SystemCallError
      nil
    end

    USAGE = 'Usage: shaka claude-stop-hook < STOP_HOOK_INPUT_JSON'

    def self.run(arguments, input: $stdin, error: $stderr)
      if arguments.include?('--help')
        puts USAGE
        return ALLOW
      end

      status, message = new.call(input.read)
      error.puts(message) if message
      status
    end

    def initialize(runner: Runner)
      @runner = runner
    end

    # Returns [exit status, message for Claude Code or nil].
    def call(text)
      payload = JSON.parse(text)
      return [ALLOW, nil] unless payload.is_a?(Hash) && payload['stop_hook_active'] != true

      check(payload['cwd'].is_a?(String) ? payload['cwd'] : Dir.pwd)
    rescue JSON::ParserError
      [ALLOW, nil]
    end

    private

    def check(cwd)
      root = run('git', '-C', cwd, 'rev-parse', '--show-toplevel')
      branch = root && run('git', '-C', root, 'symbolic-ref', '--quiet', '--short', 'HEAD')
      # The head `branch push` records marks a Shaka task branch; without it no network call runs.
      pushed = branch && run('git', '-C', root, 'config', '--local', '--get', "branch.#{branch}.shakaAcceptedHead")
      return [ALLOW, nil] unless pushed&.match?(SHA)

      pull = open_pull(root, branch)
      return [ALLOW, nil] unless pull

      owed = owed(root, pull, pushed)
      owed.empty? ? [ALLOW, nil] : [BLOCK, message(pull, owed)]
    end

    def open_pull(root, branch)
      found = parse(run('gh', 'pr', 'view', branch, '--json', 'url,state', chdir: root))
      match = found['url'].to_s.match(PULL) if found.is_a?(Hash) && found['state'] == 'OPEN'
      { repository: match[1], number: match[2], url: found['url'] } if match
    end

    def owed(root, pull, pushed) = handoff_items(root, pull, pushed) + unpushed(root, pushed)

    def handoff_items(root, pull, pushed)
      ref = default_head(pull.fetch(:repository))
      return [] unless ref

      report = parse(run(RbConfig.ruby, '--disable-gems', '--disable-rubyopt', HELPER, 'handoff',
                         pull.fetch(:repository), pull.fetch(:number), '--head', pushed,
                         '--root', root, '--ref', ref, chdir: root))
      report.is_a?(Hash) && report['owed'].is_a?(Array) ? report['owed'].map(&:to_s) : []
    end

    def unpushed(root, pushed)
      local = run('git', '-C', root, 'rev-parse', 'HEAD')
      return [] if local.nil? || local == pushed

      ["Local commit #{local[0, 7]} is not the head this checkout pushed; push or reconcile it."]
    end

    def default_head(repository)
      owner, name = repository.split('/', 2)
      query = 'query($owner:String!,$name:String!){repository(owner:$owner,name:$name)' \
              '{defaultBranchRef{target{oid}}}}'
      found = run('gh', 'api', 'graphql', '-f', "query=#{query}", '-f', "owner=#{owner}", '-f', "name=#{name}",
                  '--jq', '.data.repository.defaultBranchRef.target.oid')
      found if found&.match?(SHA)
    end

    def message(pull, owed)
      ["Shaka: #{pull.fetch(:url)} still owes work before this turn ends:", *owed.map { "- #{it}" },
       'Settle each item and run handoff again before stopping.',
       'If an item does not apply, such as a monitor that will wake this session, say why and stop.'].join("\n")
    end

    def run(*command, chdir: Dir.pwd)
      output = @runner.call(*command, chdir:)
      output&.strip
    end

    def parse(text)
      JSON.parse(text) if text && !text.empty?
    rescue JSON::ParserError
      nil
    end
  end
end
