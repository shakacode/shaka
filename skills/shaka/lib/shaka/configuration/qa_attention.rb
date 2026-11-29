# frozen_string_literal: true

require 'yaml'
require_relative '../error'
require_relative 'paths'
require_relative '../repository_config/duplicate_keys'

module Shaka
  module Configuration
    # Resolves the meaning of an existing awaiting-qa label when the caller supplied no settings ref.
    class QaAttention
      def initialize(github)
        @github = github
      end

      def verify_transition!(current, wanted = nil, settings_known:)
        refuse_unanswered_decision!(current, wanted)
        return if settings_known
        return unless wanted == Attention::LABELS['merge'] || current.any? { |name| name.casecmp?(Attention::QA_LABEL) }
        return unless managed?

        raise Error, 'Pass --ref with the trusted default-branch commit to resolve the QA policy.'
      end

      def managed?
        source = team_config
        return false unless source

        RepositoryConfig::DuplicateKeys.check(source, filename: Paths::CONTRACT)
        settings = YAML.safe_load(source, aliases: false)
        merge = settings['merge'] if settings.is_a?(Hash)
        labels = merge.fetch('required_labels', []) if merge.is_a?(Hash)
        !labels.is_a?(Array) || !labels.empty?
      rescue Error, Psych::Exception, ArgumentError
        true # Require an explicit ref when the default-branch policy cannot be read.
      end

      private

      def refuse_unanswered_decision!(current, wanted)
        unless wanted == Attention::QA_LABEL && current.any? { |label| label.casecmp?(Attention::LABELS['answer']) }
          return
        end

        raise Error, 'Resolve awaiting-answer before waiting for QA.'
      end

      # The Contents API defaults to the repository's default branch.
      def team_config
        root = "repos/#{@github.repository}/contents"
        file = @github.api("#{root}/#{Paths::CONTRACT}")
        content = file['content']
        return content.delete("\n").unpack1('m0') if file.values_at('type', 'encoding') == %w[file base64] &&
                                                     content.is_a?(String)

        raise Error, 'GitHub did not return team settings as a file.'
      rescue Error => e
        raise unless e.http_status == 404

        # A missing file and missing repository Contents access can both return 404.
        @github.api(root, expected: Array)
        nil
      end
    end
  end
end
