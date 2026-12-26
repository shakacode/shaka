# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'
require 'shaka/doctor'

# Builds a Doctor whose every outside dependency is supplied, so each test states exactly
# the machine it describes instead of inheriting the one it runs on.
module DoctorHelper
  INSTALLED = "gh version 2.64.0 (2026-09-01)\n"
  GIT = "git version 2.45.0\n"
  WRITABLE = '{"nameWithOwner":"owner/repo","viewerPermission":"WRITE"}'
  NO_QUEUE = '{"data":{"repository":{"mergeQueue":null}}}'
  EXECUTABLE = ->(_name, _path, _root) { true }
  INSTALLED_STATE = lambda do
    { 'state' => 'A1', 'title' => 'Default install, one host', 'severity' => 'ok',
      'location' => '/home/.local/share/shaka/source' }
  end
  # An empty home, so no test reads the skill folders of the machine it runs on.
  EMPTY_HOME = Dir.mktmpdir('doctor-home')
  Minitest.after_run { FileUtils.remove_entry(EMPTY_HOME) }
  DEFAULTS = { root: nil, environment: { 'SHAKA_MACHINE_ALIAS' => 'm5' }, responses: {}, runner: nil,
               usage_files: nil, usage_source: nil, host_name: 'test-machine.local', host: 'claude-code',
               ruby_version: RUBY_VERSION, cursor_stop_hook: false, executable: EXECUTABLE,
               installation_status: INSTALLED_STATE, home: EMPTY_HOME }.freeze

  def doctor(**overrides)
    options = DEFAULTS.merge(overrides)
    subject = Shaka::Doctor.new(root: options[:root] || File.expand_path('..', __dir__),
                                host: options[:host], environment: options[:environment],
                                system: stub_system(options))
    [subject.report, subject.blocked?]
  end

  def stub_system(options)
    Shaka::Doctor::System.new(runner: options[:runner] || stub_gh(options[:responses]),
                              usage_source: options[:usage_source] || ->(_host) { options[:usage_files] || [__FILE__] },
                              host_name: options[:host_name], ruby_version: options[:ruby_version],
                              cursor_stop_hook: -> { options[:cursor_stop_hook] }, executable: options[:executable],
                              installation_status: options[:installation_status], home: options[:home])
  end

  def check_names(report) = report.scan(/^\[\w+\] ([^\n]+?) —/).flatten.sort

  def evidence_response(argv)
    if argv.last.include?('target: defaultBranchRef')
      return [JSON.generate(data: { repository: { target: { name: 'main', refUpdateRule: nil } } }), '', true]
    end
    return ['{"workflows":[],"total_count":0}', '', true] if argv.last.include?('actions/workflows?')

    ['[]', '', true] if argv.last.include?('rules/branches/')
  end

  def stub_gh(responses)
    lambda do |argv, _chdir = nil|
      next responses.fetch(:git, [GIT, '', true]) if argv == %w[git version]
      next responses.fetch(:git_config, ['', '', true]) if argv == %w[git config --get user.name]

      evidence = evidence_response(argv)
      next evidence if evidence
      next responses.fetch(:queue, [NO_QUEUE, '', true]) if argv.take(3) == %w[gh api graphql]

      key = argv.include?('--version') ? :version : :view
      responses.fetch(key, key == :version ? [INSTALLED, '', true] : [WRITABLE, '', true])
    end
  end
end
