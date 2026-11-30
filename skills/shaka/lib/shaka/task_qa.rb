# frozen_string_literal: true

require 'yaml'
require_relative 'configuration/paths'
require_relative 'defaults'
require_relative 'error'
require_relative 'publication/managed_region'
require_relative 'repository_config/duplicate_keys'

module Shaka
  # The managed PR description carries the task's QA requirement across authors and heads.
  module TaskQa
    KEY = 'qa-required'
    MARK = '<!-- shaka:qa-required -->'
    MARK_LINE = /^#{MARK}$/
    RECORD = /^#{MARK}\n#{Publishing::OPEN_MARK}$/
    DEFAULT_APPROVALS = Defaults.fetch('runtime', 'qa_approval_labels')

    def self.required?(github)
      pull = github.api("repos/#{github.repository}/pulls/#{github.number}")
      body = pull.fetch('body') { raise Error, 'GitHub did not return the PR description needed to check QA.' }
      recorded?(body)
    end

    def self.recorded?(body)
      raise Error, 'GitHub returned a malformed PR description.' unless body.nil? || body.is_a?(String)
      return false unless body&.match?(MARK_LINE)
      return true if body.match?(RECORD) && Publishing.managed_region(body)

      raise Error, 'Repair the managed PR description before changing a recorded QA requirement.'
    end

    # Keep the marker just outside the rendered region so an older description writer preserves it.
    def self.record(body)
      return body if recorded?(body)

      prefix, opening, rest = body.partition(Publishing::OPEN_MARK)
      separator = prefix.empty? || prefix.end_with?("\n") ? '' : "\n"
      "#{prefix}#{separator}#{MARK}\n#{opening}#{rest}"
    end

    def self.requested?(content)
      value = content.fetch('qa_required', false)
      return value if [true, false].include?(value)

      raise Error, 'Publication qa_required must be true or false.'
    end

    # Ref-free cleanup may retire a managed QA wait but leaves a same-named team hold in place.
    def self.manages_attention?(github, hold:, recorded: nil)
      return false unless recorded.nil? ? required?(github) : recorded
      return !hold.label(['awaiting-qa']) if hold

      !team_holds_qa?(github)
    rescue Error
      false
    end

    def self.team_holds_qa?(github)
      source = team_config(github)
      return false unless source

      RepositoryConfig::DuplicateKeys.check(source, filename: Configuration::Paths::CONTRACT)
      labels = configured_holds(YAML.safe_load(source, aliases: false))
      !labels.is_a?(Array) || labels.any? { |label| !label.is_a?(String) || label.casecmp?('awaiting-qa') }
    rescue Error, Psych::Exception, ArgumentError
      true
    end
    private_class_method :team_holds_qa?

    def self.configured_holds(settings)
      merge = Hash.try_convert(settings)&.fetch('merge', {})
      Hash.try_convert(merge)&.fetch('hold_labels', [])
    end
    private_class_method :configured_holds

    # The Contents API reads the default branch. A second read distinguishes missing settings from denied access.
    def self.team_config(github)
      root = "repos/#{github.repository}/contents"
      file = github.api("#{root}/#{Configuration::Paths::CONTRACT}")
      content = file['content']
      return content.delete("\n").unpack1('m0') if file.values_at('type', 'encoding') == %w[file base64] &&
                                                   content.is_a?(String)

      raise Error, 'GitHub did not return the default-branch team settings.'
    rescue Error => e
      raise unless e.http_status == 404

      github.api(root, expected: Array)
      nil
    end
    private_class_method :team_config
  end
end
