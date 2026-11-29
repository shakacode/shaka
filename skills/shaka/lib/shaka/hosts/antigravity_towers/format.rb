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

      def valid_list_page?(response)
        batch, token = response.values_at('conversations', 'nextPageToken')
        !response.key?('error') && (response.empty? || response.key?('conversations')) &&
          (batch.nil? || batch.is_a?(Array)) && optional_string?(token)
      end

      def valid_conversation_hash?(value)
        value.is_a?(Hash) && Client.valid_id?(value['id']) && valid_sections?(value)
      end

      def valid_sections?(value)
        %w[metadata annotations state].all? { |key| value[key].nil? || value[key].is_a?(Hash) } &&
          valid_metadata?(value['metadata']) && valid_annotations?(value['annotations']) && valid_state?(value['state'])
      end

      def valid_metadata?(meta)
        return true if meta.nil?

        optional_string?(meta['projectId']) && optional_string_array?(meta['tags'])
      end

      def valid_annotations?(ann)
        return true if ann.nil?

        optional_string?(ann['title']) && optional_string_array?(ann['tags']) &&
          %w[pinned starred archived].all? { |key| optional_bool?(ann[key]) }
      end

      def valid_state?(state)
        state.nil? || (optional_string?(state['runState']) && optional_string?(state['summary']))
      end

      def optional_string?(value) = value.nil? || value.is_a?(String)
      def optional_bool?(value) = value.nil? || value == true || value == false
      def optional_string_array?(value) = value.nil? || (value.is_a?(Array) && value.all?(String))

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
