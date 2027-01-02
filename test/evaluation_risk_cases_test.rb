# frozen_string_literal: true

require 'digest'
require_relative 'test_helper'
require_relative '../eval/risk-replay/build'

class EvaluationRiskCasesTest < Minitest::Test
  DESCRIPTION = <<~MARKDOWN
    **Recommendation: Merge** · **Risk: High** · hidden
    ## Summary
    Keep the last file.
    ## Intent
    **Why:** Copies can fail.
    **Task:** hidden
    **Safe because:** The original survives.
    **Scope:** The copy command. (1 file, +8 / −3 lines)
    ## Risk and review
    **Why high**, from the checkpoint:
    > hidden reason
    **Scope:** hidden
    ## Verification
    <!-- shaka:verification-line -->
    **Validation and review:** hidden
    **Not verified:** Other platforms.
    <details>
    <summary>Evidence and limitations</summary>
    - Checked `copy` with no space left.
    <details>
    <summary>Review history</summary>
    - hidden
    </details>
    </details>
    ## WIP Details
    - hidden
  MARKDOWN

  def test_only_description_evidence_reaches_the_reviewer
    packet = RiskCases.packet(DESCRIPTION)
    assert_equal 'Keep the last file.', packet.fetch('summary')
    assert_equal 'The copy command.', packet.dig('intent', 'scope')
    assert_equal ['Checked `copy` with no space left.'], packet.dig('verification', 'checks')
    assert_equal 'Other platforms.', packet.dig('verification', 'not_verified')
    refute_match(/hidden|high|merge/i, JSON.generate(packet))
  end

  def test_missing_evidence_cannot_pull_in_later_review_bullets
    assert_raises(ArgumentError) { RiskCases.packet(DESCRIPTION.sub('- Checked', 'Checked')) }
  end

  CASES = File.expand_path('../eval/risk-replay', __dir__)
  MANIFEST = File.join(CASES, 'v2.jsonl')
  DESCRIPTIONS = File.join(CASES, 'v2-descriptions.jsonl')
  # Pin the reviewed bytes, including omissions that no general pattern can detect (e.g. a reason in ordinary prose).
  PACKET_DIGEST = '3a596d17d67b79773f8003f1ef23a5595bee2181b08a82d6a006565cdc6fff45'
  MANIFEST_DIGEST = '5cd62743d520faa109d4c22a8c69a864b692327fd3abb1a8ecd7f65a95e0c640'

  def test_manifest_preserves_the_original_sample_and_separate_example
    lines = File.read(MANIFEST).gsub("\r\n", "\n")
    assert_equal MANIFEST_DIGEST, Digest::SHA256.hexdigest(lines)
    numbers = lines.each_line.map { |line| JSON.parse(line).fetch('pr') }
    assert_equal 1815, numbers.pop
    assert_equal 111, numbers.size
    assert_equal(25, numbers.count { |number| (number % 5).zero? })
  end

  def test_every_packet_rebuilds_offline_without_answers_or_operational_metadata
    Dir.mktmpdir do |root|
      first = generate(root, 'first')
      assert_equal 112, first.size
      assert_equal first, generate(root, 'second')
      assert_equal PACKET_DIGEST, Digest::SHA256.hexdigest(first.join)
      first.each { |bytes| assert_blind(bytes) }
    end
  end

  def test_a_different_rated_head_stops_generation
    Dir.mktmpdir do |source|
      FileUtils.cp(MANIFEST, source)
      File.write(File.join(source, File.basename(DESCRIPTIONS)), File.read(DESCRIPTIONS).sub(/[a-f0-9]{40}/, 'a' * 40))
      out = File.join(source, 'packets')
      assert_raises(ArgumentError) { RiskCases.build(out, source:) }
      refute_path_exists out
    end
  end

  private

  def generate(root, name)
    directory = File.join(root, name)
    RiskCases.build(directory)
    Dir.glob(File.join(directory, '*.json')).map { |path| File.binread(path) }
  end

  def assert_blind(bytes)
    packet = JSON.parse(bytes)
    Shaka::PostImplementationPacket.build(packet)
    assert_equal %w[summary intent verification checkpoint], packet.keys
    refute_match(/\b(?:low|medium|high|disposition|issuecomment|attestation)\b/i, bytes)
    refute_match(%r{https?://|shaka:(?!:)|\b[0-9a-f]{7,}\b|/Users/|/private/|/tmp/|WIP Details|AI spend|\$\d}i, bytes)
    refute_match(/Recommendation:|Risk:|merged as|post-implementation|checkpoint-risk-reasons/i, bytes)
  end
end
