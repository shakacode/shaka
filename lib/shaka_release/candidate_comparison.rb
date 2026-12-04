# frozen_string_literal: true

require 'digest'
require 'json'
require 'uri'
require_relative 'candidate'

module ShakaRelease
  # The maintainer's record of testing a candidate against the previous release: fixed tasks run on
  # both (regression checks) and one row per user-visible change in the release (change checks).
  # Ruby checks its shape and that every check passed with evidence; the person judges the evidence.
  class CandidateComparison
    include Shell

    RELEASE = /\Av\d+\.\d+\.\d+\z/
    KINDS = %w[regression change].freeze

    attr_reader :candidate

    # The result the maintainer supplied, or nil when they chose to skip the comparison.
    def self.choose(root:, commit:, path:, skip:)
      raise Shaka::Error, 'choose --candidate-result or --skip-candidate-comparison' if skip == !path.nil?

      new(root:, path:, commit:) if path
    end

    # The approval's candidate fields; a nil comparison records the skip.
    def self.approval_fields(comparison)
      { 'candidate' => comparison&.candidate&.name,
        'candidate_comparison' => comparison ? comparison.record : { 'status' => 'skipped' } }
    end

    def initialize(root:, path:, commit:)
      @path = path
      read
      @candidate = Candidate.new(root:, name: @result['candidate'])
      refuse "candidate result is for another commit, not #{commit}" unless @result['commit'] == commit
      check_baseline
      check_checks
    end

    def record
      { 'status' => 'passed', 'path' => File.expand_path(@path), 'sha256' => @sha256,
        'baseline' => @result['baseline'] }
    end

    private

    def read
      bytes = File.binread(@path)
      @sha256 = Digest::SHA256.hexdigest(bytes)
      @result = JSON.parse(bytes)
      refuse 'candidate result must hold a JSON object' unless @result.is_a?(Hash)
    rescue SystemCallError, JSON::ParserError => e
      refuse "candidate result is unreadable: #{e.class}"
    end

    def check_baseline
      baseline = @result['baseline']
      refuse 'candidate result baseline must be a release tag vX.Y.Z older than the candidate' unless
        baseline.is_a?(String) && baseline.match?(RELEASE) &&
        Gem::Version.new(baseline.delete_prefix('v')) < Gem::Version.new(@candidate.version)
      refuse "candidate result baseline #{baseline} is not an annotated release tag on shakacode/shaka" unless
        @candidate.remote_tag(baseline)
    end

    def check_checks
      checks = @result['checks']
      refuse 'candidate result needs checks' unless checks.is_a?(Array) && checks.all?(Hash)
      refuse 'candidate result has no regression check' unless checks.any? { it['kind'] == 'regression' }
      checks.each { check_entry(it) }
    end

    # A parsed https URL with a usable port and a host that names something, so a placeholder such as
    # https://... is refused. The maintainer judges what the link shows.
    def link?(text)
      uri = URI.parse(text.to_s)
      uri.is_a?(URI::HTTPS) && uri.host.to_s.match?(/[[:alnum:]]/) && uri.port.between?(1, 65_535)
    rescue URI::InvalidURIError
      false
    end

    def check_entry(check)
      name = check['name'].to_s.inspect
      refuse "candidate check #{name} must be a #{KINDS.join(' or ')} check" unless KINDS.include?(check['kind'])
      refuse "candidate result has a check that did not pass: #{name}" unless check['result'] == 'pass'
      refuse "candidate check #{name} needs an https link to its evidence" unless link?(check['evidence'])
    end
  end
end
