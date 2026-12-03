# frozen_string_literal: true

require_relative 'test_helper'
require_relative 'repository_fixture'
require_relative 'cli_opening_check_fakes'
require_relative '../skills/shaka/lib/shaka/usage/review_cost_history'

class CliReviewCostRecoveryTest < Minitest::Test
  include CliOpeningCheckFakes

  COMMAND = SHAKA_COMMAND
  ROOT = File.expand_path('..', __dir__)
  SUMMARY = 'Recover historic review estimates.'

  def test_1276_republish_preserves_the_recovered_total
    exercise(1276, '$7.13', '30 rounds. 0 have unknown')
  end

  def test_1253_republish_preserves_two_unpriced_reviews
    exercise(1253, '$4.32+', '4 rounds. 2 have unknown')
  end

  private

  def exercise(number, total, note)
    Dir.mktmpdir do |dir|
      seed(dir, number)
      publish(dir, ['--recover-review-costs'])
      File.unlink(File.join(dir, 'ledgers.json')) # The second publication cannot fetch ledgers.
      publish(dir, [])
      body = File.read(File.join(dir, 'published.md'))
      assert_includes body, "**Estimated token costs:** #{total}"
      assert_includes body, note
      assert_equal 1, body.scan(Shaka::ReviewCostSnapshot::PREFIX).size
    end
  end

  attr_reader :description_flags

  def publish(dir, flags)
    @description_flags = flags
    _, error, status = run_description(dir)
    assert_predicate status, :success?, error
  end

  def seed(dir, number)
    text = File.read(File.join(__dir__, "fixtures/review_cost_history/pr-#{number}.txt")).gsub('shakacode/shaka',
                                                                                               'owner/repo')
    File.write(File.join(dir, 'ledgers.json'), JSON.generate(comments(text)))
    seed_records(dir, Shaka::UsageRecords.parsed_blocks(text))
  end

  def seed_records(dir, blocks)
    block, identity = blocks.last
    @record = identity.merge('columns' => JSON.parse(block[Shaka::UsageDetails::HIDDEN, 1]))
    native = blocks.map(&:first).join("\n\n")
    File.write(File.join(dir, 'published.md'), "<!-- shaka:begin -->\n#{native}\n<!-- shaka:end -->")
  end

  def comments(text)
    text.scan(%r{<!-- shaka:reply:.*?</details>}m).map { |body| { 'body' => body, 'user' => { 'login' => 'writer' } } }
  end

  def description_content = super.merge('usage' => { 'records' => [@record], 'note' => '' })

  def fake_gh
    super.sub("puts JSON.generate('body' => '', 'head' => { 'sha' => 'c' * 40 }, 'changed_files' => 0)", pull_response)
         .sub("when 'markdown'", ledger_routes)
  end

  def pull_response
    <<~CODE
      repo = { 'repo' => { 'full_name' => 'owner/repo' } }
      body = File.read(File.join(ENV.fetch('HOME'), 'published.md'))
      puts JSON.generate('number' => 1, 'body' => body, 'head' => repo.merge('sha' => 'c' * 40), 'base' => repo, 'changed_files' => 0)
    CODE
  end

  def ledger_routes
    <<~'CODE'.rstrip
      when %r{issues/1/comments\?} then puts File.read(File.join(ENV.fetch('HOME'), 'ledgers.json'))
      when %r{collaborators/writer/permission}
        puts JSON.generate('user' => {'login' => 'writer'}, 'permission' => 'write')
      when 'markdown'
    CODE
  end
end
