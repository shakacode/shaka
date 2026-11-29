# frozen_string_literal: true

require_relative 'client'
require_relative 'format'

module Shaka
  module AntigravityTowers
    # High-level tower operations built on Client: inspect, fully paginate, stamp self, and launch chats.
    class Actions
      MAX_PAGES = 200
      PAGE_SIZE = 100

      def initialize(client) = (@client = client)

      def get(id: nil)
        target = id || @client.conversation_id
        conversation = Format.validated(@client.get_conversation(target), expected_id: target)
        return error('invalid_response') unless conversation

        { 'status' => 'ok', 'self_id' => @client.conversation_id, 'project_id' => @client.project_id,
          'conversation' => Format.normalize(conversation) }
      end

      def list(project_id: nil, tag: nil)
        pages = collect_pages(project_id:)
        return pages if pages['status'] == 'error'

        conversations = filter_conversations(pages[:items], tag:)
        return error('invalid_response') unless conversations

        { 'status' => 'ok', 'self_id' => @client.conversation_id, 'project_id' => @client.project_id,
          'pages_read' => pages[:count], 'complete' => true, 'conversations' => conversations }
      end

      def stamp(title:, pin: false, tags: [])
        return error('invalid_title') unless Format.valid_title?(title)
        return error('invalid_tag') unless Format.valid_tags?(tags)

        current = Format.validated(@client.get_conversation, expected_id: @client.conversation_id)
        return error('invalid_response') unless current

        @client.update_self_annotations(merged_annotations(current, title:, pin:, tags:))
        verify_stamp(title:, pin:, tags:)
      end

      def create(prompt:, title: nil, project_id: nil, tags: [], model: nil)
        return error('invalid_prompt') unless Format.valid_prompt?(prompt)
        return error('invalid_title') if title && !Format.valid_title?(title)
        return error('invalid_tag') unless Format.valid_tags?(tags)

        payload = build_create_payload(prompt:, title:, project_id:, tags:, model:)
        conversation = Format.extract_created(@client.create_conversation(payload))
        return error('invalid_response') unless conversation

        { 'status' => 'ok', 'conversation' => Format.normalize(conversation) }
      end

      private

      def collect_pages(project_id:)
        state = { seen: {}, items: [], token: nil, count: 0 }
        loop do
          step = fetch_page(state, project_id:)
          return step if step.is_a?(Hash)
          return { count: state[:count], items: state[:items] } if step == :done
        end
      end

      def fetch_page(state, project_id:)
        return error('pagination_incomplete') if state[:count] >= MAX_PAGES

        response = @client.list_conversations(page_size: PAGE_SIZE, page_token: state[:token], project_id:)
        batch, token = response.values_at('conversations', 'nextPageToken')
        return error('invalid_response') unless valid_page_fields?(batch, token)

        advance_page(state, batch, token.to_s)
      end

      def valid_page_fields?(batch, token) = (batch.nil? || batch.is_a?(Array)) && (token.nil? || token.is_a?(String))

      def advance_page(state, batch, next_token)
        state[:items].concat(batch) if batch
        state[:count] += 1
        return :done if next_token.empty?
        return error('pagination_incomplete') if state[:seen][next_token]

        state[:seen][next_token] = true
        state[:token] = next_token
        :continue
      end

      def filter_conversations(items, tag:)
        return nil unless items.all? { |raw| Format.valid_conversation_hash?(raw) }

        by_id = deduplicate(items)
        by_id&.values&.select { |entry| include_entry?(entry, tag) }
      end

      def deduplicate(items)
        items.each_with_object({}) do |raw, by_id|
          entry = Format.normalize(raw)
          prior = by_id[entry['id']]
          return nil if prior && ownership_key(prior) != ownership_key(entry)

          by_id[entry['id']] ||= entry
        end
      end

      def ownership_key(entry) = [entry['project_id'], entry['title'], entry['archived'], entry['tags'].sort]

      def include_entry?(entry, tag) = !entry['archived'] && (tag.nil? || entry['tags'].include?(tag))

      def verify_stamp(title:, pin:, tags:)
        readback = Format.validated(@client.get_conversation, expected_id: @client.conversation_id)
        return error('invalid_response') unless readback

        normalized = Format.normalize(readback)
        return { 'status' => 'ok', 'conversation' => normalized } if stamp_matches?(normalized, title:, pin:, tags:)

        { 'status' => 'error', 'reason' => 'readback_mismatch', 'conversation' => normalized }
      end

      def stamp_matches?(conversation, title:, pin:, tags:)
        conversation['title'] == title && (!pin || conversation['pinned'] == true) &&
          tags.all? { |tag| conversation['annotation_tags'].include?(tag) }
      end

      def merged_annotations(current, title:, pin:, tags:)
        existing = current['annotations'].is_a?(Hash) ? current['annotations'].dup : {}
        existing['title'] = title
        existing['pinned'] = true if pin
        existing['tags'] = (Format.string_array(existing['tags']) + tags).uniq if tags.any?
        existing
      end

      def build_create_payload(prompt:, title:, project_id:, tags:, model:)
        resolved_project = project_id || @client.project_id
        { 'prompt' => [{ 'text' => prompt }], 'projectId' => Format.non_empty(resolved_project), 'title' => title,
          'tags' => (tags.uniq if tags.any?), 'model' => Format.non_empty(model) }.compact
      end

      def error(reason) = { 'status' => 'error', 'reason' => reason }
    end
  end
end
