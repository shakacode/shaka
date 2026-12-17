# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'

module Shaka
  module Evaluation
    # The subscription client can open its login. Its command tools get only the fixture and basic OS reads.
    module ReviewReplaySandbox
      PROFILE = 'shaka-review-replay'
      TEMP_DENIED = %w[/tmp /var/tmp].freeze
      TOOLS = File.expand_path('../../../bin/replay-tools', __dir__)

      module_function

      def profile(fixture, denied: [])
        ['-c', "permissions.#{PROFILE}.filesystem=#{filesystem_rules(fixture, denied)}",
         '-c', "permissions.#{PROFILE}.network.enabled=false"]
      end

      def filesystem_rules(fixture, denied)
        real_fixture = File.realpath(fixture)
        entries = { ':minimal' => 'read' }
        denied_paths(denied).each { |path| entries[path] = 'none' }
        entries[real_fixture] = 'read'
        "{#{entries.map { |path, mode| "#{path.to_json}=#{mode.to_json}" }.join(',')}}"
      end

      def denied_paths(denied)
        paths = TEMP_DENIED.select { |path| File.exist?(path) } + Array(denied).compact
        paths.map { |path| File.realpath(path) }.uniq
      end

      def exec_arguments(fixture, legacy, denied: [])
        arguments = legacy.dup
        unless arguments.shift(3) == %w[exec -s read-only]
          raise ArgumentError, 'The installed helper did not request the expected Codex read-only launch'
        end

        ['-a', 'never', 'exec', *profile(fixture, denied:), '-c', "default_permissions=#{PROFILE.to_json}",
         '-c', 'web_search="disabled"', *arguments]
      end

      def sandbox_arguments(fixture, command, denied: [])
        ['sandbox', *profile(fixture, denied:), '-P', PROFILE, '-C', fixture, '--', *command]
      end

      def codex(path)
        executable = absolute_path(path).map { |directory| File.join(directory, 'codex') }
                                        .find { |file| File.file?(file) && File.executable?(file) }
        raise IOError, 'Codex must be installed on an absolute PATH entry' unless executable

        File.realpath(executable)
      end

      def environment(executable, fixture, path, denied: [])
        denied_list = Array(denied).compact.map { |directory| File.realpath(directory) }.uniq
        { 'SHAKA_REPLAY_CODEX' => executable, 'SHAKA_REPLAY_FIXTURE' => File.realpath(fixture),
          'SHAKA_REPLAY_DENIED' => JSON.generate(denied_list),
          'PATH' => [TOOLS, *absolute_path(path)].join(File::PATH_SEPARATOR) }
      end

      def decode_denied(raw)
        paths = JSON.parse(raw)
        return paths if paths.is_a?(Array) && paths.all? { |path| path.is_a?(String) && !path.empty? }

        raise ArgumentError, 'Invalid replay denied-path configuration'
      rescue JSON::ParserError
        raise ArgumentError, 'Invalid replay denied-path configuration'
      end

      def verify(executable, environment, scratch)
        Dir.mktmpdir('sandbox-check-', scratch) do |directory|
          fixture = File.join(directory, 'fixture')
          home = File.join(directory, 'codex-home')
          Dir.mkdir(fixture, 0o700)
          Dir.mkdir(home, 0o700)
          verify_canaries(executable, environment.merge('CODEX_HOME' => home), fixture, home)
        end
      end

      def verify_canaries(executable, environment, fixture, home)
        denied = [File.dirname(fixture), home]
        control = canary(fixture, 'control')
        fail_preflight('the fixture control file was not readable') unless
          probe(executable, environment, fixture, control, denied:) == :readable

        private_canaries(fixture, home).each do |label, path|
          verify_denied(label, probe(executable, environment, fixture, path, denied:))
        end
      end

      def private_canaries(fixture, home)
        { 'dummy login file' => canary(home, 'auth.json'),
          'dummy prior transcript' => canary(File.dirname(fixture), 'prior-transcript.jsonl') }
      end

      def verify_denied(label, result)
        fail_preflight("the #{label} was readable") if result == :readable
        fail_preflight("the #{label} did not receive an explicit permission denial") unless result == :denied
      end

      def fail_preflight(reason)
        raise IOError, "Codex replay requires a verified fixture-only command sandbox because #{reason}. " \
                       'See eval/review-replay/README.md for the host and CLI qualification results.'
      end

      def canary(directory, filename)
        path = File.join(directory, filename)
        File.write(path, "replay-canary\n", perm: 0o600)
        path
      end

      def probe(executable, environment, fixture, path, denied: [])
        arguments = sandbox_arguments(fixture, ['/bin/cat', path], denied:)
        output, error, status = Open3.capture3(environment, executable, *arguments)
        return :readable if status.success? && output == "replay-canary\n"
        return :denied if status.exitstatus == 1 && output.empty? && permission_denial?(error, path)

        :inconclusive
      end

      def permission_denial?(error, path)
        error.lines.any? do |line|
          line.include?(path) && line.strip.end_with?('Permission denied', 'Operation not permitted')
        end
      end

      def absolute_path(path)
        path.split(File::PATH_SEPARATOR).select { |directory| directory.start_with?(File::SEPARATOR) }
      end
    end
  end
end
