# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'repository_fixture'
require_relative 'cli_opening_check_fakes'
require_relative 'support/in_process_cli'
require 'json'
require 'shaka/publication/merge_warning_region'

module CliDescriptionDecisionsRun
  def run_description(dir, root:, env: {}, decisions: true, ref: fixture_ref(root))
    @decisions = decisions == true ? ['Which base?'] : decisions
    write_fake_commands(dir)
    content = File.join(dir, 'content.json')
    File.write(content, JSON.generate(description_content))
    options = ['--root', root, '--content-file', content, '--ref', ref]
    InProcessCli.run('description', 'owner/repo', '1', *options,
                     env: { 'PATH' => FakeCommand.path(dir), 'HOME' => dir }.merge(env))
  end

  def assert_decisions_cleared(dir, root, env)
    output, error, status = run_description(dir, root:, decisions: [], env:)
    assert_predicate status, :success?, error
    refute_includes File.read(File.join(dir, 'published.md')), 'shaka:decisions'
    assert_equal 'deleted', File.read(File.join(dir, 'released')).strip
    assert_equal 'released', JSON.parse(output).dig('attention', 'state')
  end

  def description_content
    content = super
    content['decisions'] = @decisions if @decisions
    content
  end
end

DESCRIPTION_GH = <<~'RUBY'
  require 'json'
  raw = STDIN.read
  request = raw.empty? ? {} : JSON.parse(raw)
  File.open(File.join(ENV.fetch('HOME'), 'gh-log'), 'a') { |file| file.puts ARGV.inspect }
  path = ARGV[1].to_s
  case path
  when 'repos/owner/repo/pulls/1'
    if ARGV.include?('PATCH')
      abort 'description refused' if ENV['REFUSE_DESCRIPTION']
      File.write(File.join(ENV.fetch('HOME'), 'published.md'), request.fetch('body'))
      stored = ENV['CLOUD'] ? { 'body_html' => '<table></table>' * 10 } : {}
      puts JSON.generate(request.merge(stored))
    else
      puts JSON.generate('number' => 1, 'state' => ENV.fetch('PR_STATE', 'OPEN').downcase,
                         'body' => ENV.fetch('EXISTING_BODY', ''),
                         'created_at' => ENV.fetch('PR_CREATED_AT', '2026-10-18T08:00:00Z'),
                         'head' => { 'sha' => 'c' * 40, 'repo' => { 'full_name' => ENV.fetch('PR_HEAD_REPO', 'owner/repo') } },
                         'base' => { 'ref' => 'main', 'repo' => { 'full_name' => 'owner/repo' } }, 'changed_files' => 0,
                         'merged' => ENV['PR_MERGED'] == 'true')
    end
  when %r{pulls/1/files\?} then puts '[]'
  when 'repos/owner/repo/git/matching-refs/shaka/qa-required/1/decision'
    record = { 'ref' => 'refs/shaka/qa-required/1/decision', 'object' => { 'type' => 'commit', 'sha' => 'b' * 40 } }
    puts JSON.generate(ENV['PR_QA_RECORDED'] ? [record] : [])
  when %r{issues/1/comments\?}
    posted = File.join(ENV.fetch('HOME'), 'timings-posted.md')
    comments = JSON.parse(ENV.fetch('PR_COMMENTS', '[]'))
    if File.exist?(posted)
      comments += [{ 'id' => 77, 'html_url' => 'https://github.com/owner/repo/pull/1#issuecomment-77',
                     'user' => { 'login' => 'agent' }, 'body' => File.read(posted) }]
    end
    puts JSON.generate(comments)
  when 'repos/owner/repo/issues/1/comments'
    abort "unexpected gh request: #{ARGV.inspect}" unless ENV['TIMINGS_COMMENT'] && ARGV.include?('POST')
    File.write(File.join(ENV.fetch('HOME'), 'timings-posted.md'), request.fetch('body'))
    puts JSON.generate('id' => 77, 'html_url' => 'https://github.com/owner/repo/pull/1#issuecomment-77',
                       'body' => request.fetch('body'))
  when %r{\Arepos/owner/repo/issues/comments/(\d+)\z}
    abort "unexpected gh request: #{ARGV.inspect}" unless ENV['TIMINGS_COMMENT']
    id = Regexp.last_match(1).to_i
    if ARGV.include?('GET')
      abort 'comment read refused' if ENV['TIMINGS_COMMENT'] == 'refuse-read'
      known = JSON.parse(ENV.fetch('PR_COMMENTS', '[]')).find { it['id'] == id }
      puts JSON.generate('id' => id, 'body' => ENV.fetch('COMMENT_GET_BODY') { known.to_h['body'].to_s })
    else
      abort 'timings edit refused' if ENV['TIMINGS_COMMENT'] == 'refuse-edit'
      File.write(File.join(ENV.fetch('HOME'), 'timings.md'), request.fetch('body'))
      puts JSON.generate('id' => id, 'html_url' => "https://github.com/owner/repo/pull/1#issuecomment-#{id}",
                         'body' => request.fetch('body'))
    end
  when 'user'
    abort 'viewer refused' if ENV['TIMINGS_COMMENT'] == 'refuse-viewer'
    puts JSON.generate('login' => 'agent')
  when 'checks' then puts ENV.fetch('PR_CHECKS') { abort 'no checks' }
  when %r{rules/branches/} then puts '[]'
  when 'markdown'
    abort 'gh: This GitHub API path is not available (HTTP 403)' if ENV['CLOUD']
    broken = ENV['BROKEN_COMMENT_TABLES'] && request['text'].to_s.include?('shaka:timings-rendered')
    puts JSON.generate(broken ? '<p></p>' : '<table></table>' * 10)
  when 'graphql'
    abort 'gh: GitHub GraphQL is not available from Claude Code sessions (HTTP 403)' if ENV['CLOUD']
    if request['query'].to_s.include?('timelineItems')
      waited = { '__typename' => 'LabeledEvent', 'createdAt' => '2026-10-18T08:10:00Z',
                 'label' => { 'name' => 'awaiting-answer' } }
      items = { 'pageInfo' => { 'hasNextPage' => false }, 'nodes' => [waited] }
      commits = JSON.parse(ENV.fetch('PR_COMMITS', '[]'))
      first = commits.first(1).map { |node| { 'commit' => node['commit'].slice('committedDate') } }
      pull = { 'createdAt' => ENV.fetch('PR_TIMELINE_OPENED', '2026-10-18T08:00:00Z'), 'firstCommit' => { 'nodes' => first },
               'commits' => { 'nodes' => commits }, 'timelineItems' => items }
      puts JSON.generate('data' => { 'repository' => { 'pullRequest' => pull } })
    else
      state = ENV.fetch('PR_STATE', 'OPEN')
      puts JSON.generate('data' => { 'repository' => { 'pullRequest' => { 'state' => state, 'baseRefName' => 'main' } } })
    end
  when %r{issues/1/labels\?}
    name = ENV['PR_LABEL'].to_s
    edited = File.exist?(File.join(ENV.fetch('HOME'), 'timings.md'))
    name = ENV['LABEL_AFTER_EDIT'].to_s if ENV['LABEL_AFTER_EDIT'] && edited
    puts JSON.generate(name.empty? ? [] : [{ 'name' => name }])
  when %r{issues/1/labels\z}
    abort 'label refused' if ENV['REFUSE_LABEL']
    File.write(File.join(ENV.fetch('HOME'), 'labeled'), request.fetch('labels').join(','))
    puts JSON.generate([{ 'name' => 'awaiting-answer' }])
  when %r{issues/1/labels/}
    abort "unexpected label write: #{ARGV.inspect}" unless ARGV.include?('DELETE')

    File.write(File.join(ENV.fetch('HOME'), 'released'), 'deleted')
    puts '[]'
  when 'repos/owner/repo/labels/awaiting-answer'
    puts JSON.generate('name' => 'awaiting-answer')
  else
    abort "unexpected gh request: #{ARGV.inspect} #{raw}"
  end
RUBY
