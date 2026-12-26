# frozen_string_literal: true

require_relative '../evidence_fixture'
require 'shaka/evidence/relevant_code'
require 'shaka/publication/settings'
require 'shaka/publication/verification_line'

# Builds the pull request and results a republish sees.
module KeptResultsFixture
  REPOSITORY = 'shakacode/shaka'
  URL = 'https://github.com/shakacode/shaka/pull/9#issuecomment-1'

  # Descriptions published before passes dropped their exit code; a republish still reads them.
  def published_line(head)
    '**Validation and review:** `validate` passed (exit 0); local review by openai/codex ' \
      "([attestation](#{URL})) at `#{head[0, 7]}`."
  end

  def current_line(head) = published_line(head).sub(' (exit 0)', '')

  # The helper puts the line, and any setup gaps, under the heading, and the line alone first in the fold.
  def body(head, gate = published_line(head), gaps = nil)
    section = ['## Verification', gate, *gaps].join("\n\n")
    fold = "<details>\n<summary>Evidence and limitations</summary>\n\n#{gate}\n\n</details>"
    "before\n<!-- shaka:begin -->\n#{section}\n\n#{fold}\n<!-- shaka:end -->"
  end

  def region(text) = "before\n<!-- shaka:begin -->\n#{text}\n<!-- shaka:end -->"

  # Before #1325, a routine run showed a compact sentence under the heading and the line in the fold.
  def folded_body(head)
    compact = "Validation passed; local review completed at #{head[0, 7]} ([evidence](#{URL}))."
    fold = "<summary>Evidence and limitations</summary>\n\n#{published_line(head)}\n\n- A check.\n\n</details>"
    region("## Verification\n\n#{compact}\n\n<details>\n#{fold}")
  end

  def prepare(root, ref, options, body:, head_repository: REPOSITORY)
    pull = { 'changed_files' => 0, 'body' => body, 'base' => { 'sha' => ref },
             'head' => { 'sha' => ref, 'repo' => { 'full_name' => head_repository } } }
    Shaka::PublicationSettings.prepare(root:, ref:, pull:, options: options.merge(root:), github: empty_diff)
  end

  def empty_diff
    Object.new.tap do |github|
      def github.repository = 'shakacode/shaka'
      def github.number = 1
      def github.api_list(_path) = []
    end
  end

  def changed_relevant_code
    code = Shaka::Evidence::RelevantCode
    original = code.method(:digest)
    code.define_singleton_method(:digest) { |**| 'changed' }
    yield
  ensure
    code.define_singleton_method(:digest, original)
  end

  def with_results(validation, review)
    Tempfile.create(['validation-', '.json']) do |first|
      Tempfile.create(['review-', '.json']) do |second|
        first.write(JSON.generate(validation))
        second.write(JSON.generate(review))
        first.flush
        second.flush
        yield validation: [first.path], review: [second.path]
      end
    end
  end
end
