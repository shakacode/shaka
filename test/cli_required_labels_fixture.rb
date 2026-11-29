# frozen_string_literal: true

require_relative 'cli_merge_fixture'

# Adds GitHub branch activity, label history, and attention writes to the merge fixture.
module CliRequiredLabelsFixture
  include CliMergeFixture

  QA_GH = <<~RUBY_SCRIPT
    require 'uri'

    if ARGV[0] == 'api' && ARGV[1].start_with?('repos/owner/repo/issues/1/events?')
      puts(ARGV[1].end_with?('page=1') ? ENV.fetch('QA_EVENTS', '[]') : '[]')
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1].start_with?('repos/fork/repo/activity?') &&
          URI.decode_www_form(URI.parse(ARGV[1]).query).to_h['ref'] == 'refs/heads/qa/feature'
      puts ENV.fetch('QA_ACTIVITY', '[]')
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1] =~ %r{repos/owner/repo/collaborators/(qa-writer|qa-triage)/permission}
      login = Regexp.last_match(1)
      puts JSON.generate('user' => { 'login' => login }, 'permission' => login == 'qa-writer' ? 'write' : 'read')
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1] == 'repos/owner/repo/issues/1/labels' && ARGV.include?('POST')
      File.write(ENV.fetch('ATTENTION_LABEL'), $stdin.read)
      puts '[]'
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1].start_with?('repos/owner/repo/issues/1/labels?')
      puts JSON.generate(ENV.fetch('PR_LABELS', '').split(',').map { |name| { 'name' => name } })
      exit 0
    elsif ARGV[0] == 'api' && ARGV[1].start_with?('repos/owner/repo/labels/')
      puts '{}'
      exit 0
    end
  RUBY_SCRIPT

  def qa_github(root, prefix: '')
    fake = File.join(root, 'fake-bin', 'gh')
    fixture = File.read(fake).sub("require 'json'\n") { "require 'json'\n#{prefix}#{QA_GH}" }
    fixture = fixture.sub('labels = ENV') do
      "pull['headRepository'] = { 'nameWithOwner' => 'fork/repo' }\npull['headRefName'] = 'qa/feature'\nlabels = ENV"
    end
    File.write(fake, fixture)
  end
end
