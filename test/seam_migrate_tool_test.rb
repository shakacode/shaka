# frozen_string_literal: true

require_relative 'seam_migrate_test'

# Shaka 2.0 names each local reviewer by its tool; `seam migrate --apply` rewrites 1.x entries.
class SeamMigrateToolTest < Minitest::Test
  include SeamMigrateHelpers

  def test_apply_rewrites_each_reviewer_pair_to_its_tool
    with_predecessor_repository('reviewer_pairs_shape.yml') do |root, sha|
      migrate_report(root, sha, '--apply')
      config = YAML.safe_load_file(File.join(root, '.agents/shaka/config.yml'))

      assert_equal [{ 'tool' => 'claude', 'model' => 'claude-sonnet-5-5' },
                    { 'tool' => 'codex', 'effort' => 'medium' }],
                   config.dig('review', 'local_review_agents')
    end
  end

  def test_a_pair_no_tool_runs_blocks_instead_of_guessing
    with_predecessor_repository('reviewer_pairs_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) do |data|
        data['review']['local_review_agents'] << { 'provider' => 'bedrock', 'model_family' => 'claude' }
        data
      end
      report = migrate_report(root, sha)

      assert_includes report.fetch('blocking'),
                      'review.local_review_agents[2] names bedrock/claude, which no supported tool runs; ' \
                      'set its tool by hand to one of codex, claude, grok, openrouter, gemini'
    end
  end

  def test_a_pair_that_disagrees_with_its_tool_blocks_instead_of_choosing
    with_predecessor_repository('reviewer_pairs_shape.yml') do |root, _sha|
      sha = rewrite_yaml(root) do |data|
        data['review']['local_review_agents'][1]['tool'] = 'claude'
        data
      end

      assert_includes migrate_report(root, sha).fetch('blocking'),
                      'review.local_review_agents[1] names openai/codex, which collides with its tool: claude'
    end
  end
end
