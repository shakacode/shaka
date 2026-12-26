# frozen_string_literal: true

require_relative '../evidence_fixture'
require 'shaka/prompt_show'

# Reports from reviewers Shaka did not launch, recorded through the real `review check --ledger`.
module HostRoundFixture
  include EvidenceFixture

  REPOSITORY = 'shakacode/shaka'

  private

  # A trusted base, a change on it, and a directory outside the checkout for the ledger and reports.
  def with_change(review = {})
    with_checkout('review' => review_policy(review)) do |root, _first|
      Dir.mktmpdir('shaka-host-rounds') do |outside|
        @root = root
        @base = change('trusted', file: 'AGENTS.md')
        @outside = outside
        @ledger = File.join(outside, 'rounds.json')
        yield change('first')
      end
    end
  end

  def change(text, file: 'lib.rb')
    File.write(File.join(@root, file), "puts '#{text}'\n")
    git(@root, 'add', file)
    commit(@root)
    git(@root, 'rev-parse', 'HEAD')
  end

  def written_report(head, reviewer, findings)
    path = File.join(@outside, "#{head[0, 7]}-#{reviewer}.md")
    provider = { 'codex' => 'openai', 'claude' => 'anthropic' }.fetch(reviewer)
    File.write(path, "Review by #{reviewer}.\n\n" \
                     "REVIEWED #{head} BY #{provider}/#{reviewer} EFFORT medium FINDINGS #{findings}\n")
    path
  end

  def check_arguments(head, reviewer, findings: 0, base: @base, ledger: @ledger)
    ['check', '--head', head, '--reviewer', reviewer, '--report', written_report(head, reviewer, findings),
     '--root', @root, '--settings-ref', @base, '--repository', REPOSITORY,
     '--base', base, '--ledger', ledger, '--coverage', 'T3 council delegate']
  end

  def review(*arguments)
    status = nil
    output, error = capture_io { status = Shaka::LocalReview.run(arguments) }
    [status, output.start_with?('{') ? JSON.parse(output) : error]
  end

  def recorded(head, reviewer, **)
    status, result = review(*check_arguments(head, reviewer, **))
    assert_equal 0, status, result
    result
  end

  def refused(head, reviewer, **)
    before = saved
    status, result = review(*check_arguments(head, reviewer, **))
    assert_equal 1, status
    assert_equal 'not_completed', result.fetch('status')
    assert_same_file(before)
    result.fetch('reason')
  end

  def assert_same_file(before) = before ? assert_equal(before, saved) : assert_nil(saved)

  def saved = (File.binread(@ledger) if File.exist?(@ledger))

  def rounds = JSON.parse(File.read(@ledger)).fetch('rounds')

  def triage(*findings) = Shaka::LocalReviewLedger.new(@ledger).record!({ 'findings' => findings })

  def finding(disposition, **extra)
    { 'id' => 'F1', 'summary' => 'Wrong text', 'class' => 'defect', 'disposition' => disposition,
      'reviewers' => { 'claude' => '1' } }.merge(extra.transform_keys(&:to_s))
  end

  # What stands between a new commit and its delegates: nil when the prompt can be written.
  def prompt_refusal(head, base: @base)
    status = nil
    _output, error = capture_io do
      status = Shaka::PromptShow.run(['show', 'review', '--filled', '--root', @root, '--ref', @base, '--head', head,
                                      '--base', base, '--reviewer', 'claude', '--ledger', @ledger, '--council',
                                      '--repository', REPOSITORY, '--format', 'json'])
    end
    error unless status.zero?
  end

  def comment
    content = Shaka::LocalReviewBundle.resolve(JSON.parse(File.read(@ledger)), @outside)
    Shaka::LocalReviewLoopComment.new(content, subject: ->(_) { 'S' }).parts.first
  end
end
