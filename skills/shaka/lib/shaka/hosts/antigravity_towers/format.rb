# frozen_string_literal: true

require_relative 'client'

module Shaka
  module AntigravityTowers
    # Validates inputs and normalizes ConversationService JSON payloads for tower skills.
    module Format
      module_function

      def valid_title?(title)
        title.is_a?(String) && Client.valid_utf8?(title) && !title.strip.empty? &&
          !title.include?("\n") && !title.include?("\r")
      end

      def valid_prompt?(prompt) = prompt.is_a?(String) && Client.valid_utf8?(prompt) && !prompt.strip.empty?
      def valid_tags?(tags) = tags.all? { |tag| valid_title?(tag) }

      def valid_conversation_hash?(value)
        value.is_a?(Hash) && Client.valid_id?(value['id']) &&
          %w[metadata annotations state].all? { |key| value[key].nil? || value[key].is_a?(Hash) }
      end

      def validated(raw, expected_id:)
        valid_conversation_hash?(raw) && raw['id'] == expected_id ? raw : nil
      end

      def extract_created(raw)
        candidate = raw['conversation'].is_a?(Hash) ? raw['conversation'] : raw
        valid_conversation_hash?(candidate) ? candidate : nil
      end

      def normalize(raw)
        metadata = raw['metadata'] || {}
        annotations = raw['annotations'] || {}
        state = raw['state'] || {}
        base_fields(raw['id'], metadata, annotations).merge(tag_fields(metadata, annotations), state_fields(state))
      end

      def base_fields(id, metadata, annotations)
        { 'id' => id, 'link' => "conversation://#{id}", 'project_id' => non_empty(metadata['projectId']),
          'title' => non_empty(annotations['title']), 'pinned' => annotations['pinned'] == true,
          'starred' => annotations['starred'] == true, 'archived' => annotations['archived'] == true,
          'create_time' => non_empty(metadata['createTime']) }
      end

      def tag_fields(metadata, annotations)
        meta_tags = string_array(metadata['tags'])
        ann_tags = string_array(annotations['tags'])
        { 'tags' => (meta_tags + ann_tags).uniq, 'metadata_tags' => meta_tags, 'annotation_tags' => ann_tags }
      end

      def state_fields(state)
        { 'run_state' => non_empty(state['runState']), 'summary' => non_empty(state['summary']),
          'update_time' => non_empty(state['updateTime']) }
      end

      def string_array(value)
        value.is_a?(Array) ? value.select { |item| item.is_a?(String) && !item.empty? } : []
      end

      def non_empty(value) = value.is_a?(String) && !value.empty? ? value : nil
    end
  end
end
