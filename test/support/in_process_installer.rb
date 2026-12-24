# frozen_string_literal: true

require 'tempfile'
require_relative '../../skills/shaka/lib/shaka/install/command'

# Runs the command `bin/install` dispatches to inside the test process, which saves a Ruby startup on
# every launch. Include it after InstallScenarioSupport. Git, `sh -c` next steps, and the installed helper
# still run as children. It runs this checkout's library instead of the fixture's copy, so a test about
# the copy, or about `bin/install` itself, calls spawn_bin_install.
module InProcessInstaller
  # Answers what callers ask of a Process::Status.
  Result = Data.define(:exitstatus) do
    def success? = exitstatus.zero?
  end

  # The process's own streams, read before a test can swap them.
  STREAMS = [$stdout, $stderr].freeze

  private

  def bin_install(root, *arguments, env: {})
    Tempfile.create('installer-output') do |output|
      status = with_process_state(environment.merge(env), output) do
        Shaka::Install::Command.new(File.expand_path(root)).run(arguments)
      rescue SystemExit => e # --help exits, which would otherwise end the whole test run.
        e.status
      end
      [File.read(output.path), Result.new(exitstatus: status)]
    end
  end

  # ENV itself changes, because the installer reads HOME through Dir.home and its children inherit the rest.
  # The streams are reopened, not only swapped, so text a child such as Git prints itself is caught too.
  def with_process_state(env, output)
    saved = [ENV.to_h, $stdout, $stderr]
    kept = STREAMS.map(&:dup)
    ENV.update(env)
    STREAMS.each { |stream| stream.reopen(output).sync = true }
    $stdout, $stderr = STREAMS
    yield
  ensure
    STREAMS.zip(kept) { |stream, original| stream.reopen(original) && original.close }
    ENV.replace(saved[0])
    $stdout, $stderr = saved.drop(1)
  end
end
