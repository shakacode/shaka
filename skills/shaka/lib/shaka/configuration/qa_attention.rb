# frozen_string_literal: true

require 'yaml'
require_relative 'trust_config'
require_relative '../repository_config/duplicate_keys'

module Shaka
  module Configuration
    # Resolves the meaning of an existing awaiting-qa label when the caller supplied no settings ref.
    class QaAttention
      def initialize(github)
        @trust = PublicComments::TrustConfig.new(github)
      end

      def managed?
        source = @trust.repository_text(@trust.default_base_oid, path: Paths::CONTRACT)
        return false unless source

        RepositoryConfig::DuplicateKeys.check(source, filename: Paths::CONTRACT)
        settings = YAML.safe_load(source, aliases: false)
        merge = settings['merge'] if settings.is_a?(Hash)
        labels = merge.fetch('required_labels', []) if merge.is_a?(Hash)
        !labels.is_a?(Array) || !labels.empty?
      rescue Error, Psych::Exception
        true # Require an explicit ref when the default-branch policy cannot be read.
      end
    end
  end
end
