# frozen_string_literal: true

# Stores successful opening verdicts by hash.

require 'digest'
require 'fileutils'
require 'json'
require 'tempfile'
require_relative 'opening_verdict'

module Shaka
  # Reuses only successful verdicts for the same rules, opening, model, and prompt, which holds any description
  # prose.
  class OpeningVerdictCache
    def initialize(opening:, model:, prompt:, directory:)
      key = Digest::SHA256.hexdigest([OpeningVerdict::RULES_VERSION, model, prompt, opening].join("\0"))
      @path = File.join(directory, key)
      @directory = directory
      @prompt = prompt
    end

    def read
      text = File.read(@path, encoding: 'UTF-8')
      return unless text.valid_encoding?
      return { 'status' => 'passed' } if text.strip == 'passed'

      verdict = JSON.parse(text)
      verdict.slice('status', 'reason', 'terms_only').merge('prompt' => @prompt) if valid_flag?(verdict)
    rescue SystemCallError, IOError, JSON::ParserError
      nil
    end

    def write(verdict)
      status = verdict.fetch('status')
      return unless %w[passed flagged].include?(status)

      FileUtils.mkdir_p(@directory, mode: 0o700)
      Tempfile.create('.opening-verdict-', @directory) do |file|
        file.write(status == 'passed' ? status : JSON.generate(verdict.slice('status', 'reason', 'terms_only')))
        file.close
        File.rename(file.path, @path)
      end
    rescue SystemCallError
      nil # A cache failure must not change the advisory result.
    end

    private

    def valid_flag?(verdict)
      verdict.is_a?(Hash) && verdict['status'] == 'flagged' &&
        verdict['reason'].is_a?(String) && !verdict['reason'].empty? && verdict['reason'].valid_encoding? &&
        [true, false].include?(verdict['terms_only'])
    end
  end
end
