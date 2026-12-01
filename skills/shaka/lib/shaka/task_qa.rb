# frozen_string_literal: true

require 'yaml'
require_relative 'configuration/paths'
require_relative 'defaults'
require_relative 'error'
require_relative 'merge_approval_label'
require_relative 'repository_config/duplicate_keys'

module Shaka
  # GitHub records who can apply labels. Once applied, the server's history keeps QA required.
  module TaskQa
    KEY = 'qa-required'
    DEFAULT_APPROVALS = Defaults.fetch('runtime', 'qa_approval_labels')

    def self.required?(github) = MergeApprovalLabel.latest_changes(github).key?(KEY)

    # Ref-free cleanup can retire a QA wait when team settings exist and own the label.
    def self.manages_attention?(github, hold:)
      return false if hold ? hold.label(['awaiting-qa']) : team_holds_qa?(github)

      required?(github)
    rescue Error
      false
    end

    def self.team_holds_qa?(github)
      source = team_config(github)
      return true unless source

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
