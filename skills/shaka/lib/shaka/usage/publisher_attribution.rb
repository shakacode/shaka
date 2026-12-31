# frozen_string_literal: true

require_relative '../error'
require_relative '../publication/model_name'
require_relative 'antigravity_publisher_settings'
require_relative 'claude_publisher_settings'
require_relative 'codex_publisher_settings'

module Shaka
  # Resolves publisher fields once for the header and active provenance. Reviewers stay separate.
  module PublisherAttribution
    HOST_VARIABLES = %w[CODEX_THREAD_ID CLAUDE_CODE_SESSION_ID CURSOR_CONVERSATION_ID
                        OPENCODE_SESSION_ID PI_CODING_AGENT ANTIGRAVITY_CONVERSATION_ID].freeze
    READERS = { 'CODEX_THREAD_ID' => CodexPublisherSettings,
                'CLAUDE_CODE_SESSION_ID' => ClaudePublisherSettings,
                'ANTIGRAVITY_CONVERSATION_ID' => AntigravityPublisherSettings }.freeze

    def self.prepare(content, environment: ENV)
      hosts = HOST_VARIABLES.select { |variable| present?(environment, variable) }
      reader = READERS[hosts.first] if hosts.one?
      unless reader
        refuse_family!(content)
        return content.merge('publisher_note' => 'Native publisher settings unavailable for this host; ' \
                                                 'supplied attribution is unverified.')
      end

      apply(content, reader, reader.read(environment))
    end

    # Only what the agent typed is checked. The agent may not contradict a model the host reports, so refusing
    # that one would leave nothing it could publish.
    def self.refuse_family!(content)
      [%w[identity model], %w[provenance active_model]].each do |object, field|
        next unless content[object].is_a?(Hash)

        model = content[object][field].to_s.delete_suffix(' (configured)')
        ModelName.refuse_family!(model, "Publication #{object} #{field}")
      end
    end

    def self.present?(environment, variable)
      variable == 'PI_CODING_AGENT' ? environment[variable] == 'true' : !environment[variable].to_s.empty?
    end

    def self.apply(content, reader, observed)
      result = content.merge('identity' => identity(content['identity'], reader, observed),
                             'publisher_note' => note(reader, observed))
      return result unless content['provenance'].is_a?(Hash)

      provenance = content['provenance'].merge(%w[model effort].to_h do |field|
        key = "active_#{field}"
        [key, resolve(content['provenance'][key], observed[field], key)]
      end)
      result.merge('provenance' => provenance)
    end

    def self.identity(supplied, reader, observed)
      supplied ||= {}
      raise Error, 'Native publisher attribution requires an identity object.' unless supplied.is_a?(Hash)

      resolved = supplied.slice('provider').merge((['agent'] + reader::FIELDS).to_h do |field|
        [field, resolve(supplied[field], observed[field], field)]
      end)
      resolved['model'] += reader::MODEL_SUFFIX unless resolved['model'] == 'UNKNOWN'
      resolved.merge('agent' => reader::AGENT)
    end

    def self.resolve(supplied, actual, field)
      check(supplied, actual, field)
      actual || 'UNKNOWN'
    end

    def self.check(supplied, actual, field)
      return unless actual && supplied.is_a?(String) && !supplied.empty? && supplied != 'UNKNOWN'
      return if supplied.delete_suffix(' (configured)').downcase == actual.downcase

      raise Error, "Publication #{field} conflicts with native publisher settings."
    end

    def self.note(reader, observed)
      missing = reader::FIELDS.reject { |field| observed[field] }
      gap = "UNKNOWN #{missing.join(', ')}: #{observed.fetch('reason')}." unless missing.empty?
      note = [reader::NOTE, gap].compact.join(' ')
      note unless note.empty?
    end

    private_class_method :refuse_family!, :present?, :apply, :identity, :resolve, :check, :note
  end
end
