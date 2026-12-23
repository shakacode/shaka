# frozen_string_literal: true

require 'rbconfig'
require 'json'
require 'uri'

module Shaka
  module AntigravityTowers
    # Localhost-only HTTP client for Antigravity 2.0's ConversationService.
    # Bypasses proxies, validates loopback endpoints, and keeps CSRF tokens out of errors.
    class Client
      class Failure < StandardError; end

      SERVICE = '/product.v1.ConversationService'
      LOOPBACK = %w[localhost 127.0.0.1 ::1].freeze
      EXPLICIT_PORT = %r{\A(?:\[::1\]|[^:\s/]+):\d+\z}
      SAFE_ID = /\A[A-Za-z0-9][A-Za-z0-9_-]{0,127}\z/
      ENV_KEYS = %w[ANTIGRAVITY_LS_ADDRESS ANTIGRAVITY_CSRF_TOKEN ANTIGRAVITY_CONVERSATION_ID
                    ANTIGRAVITY_PROJECT_ID].freeze
      TIMEOUT_SECONDS = 5

      def self.from_env(environment)
        address, csrf, conversation, project = env_values(environment)
        raise Failure, 'missing_env' if [address, csrf, conversation].any?(&:empty?)
        raise Failure, 'invalid_env' unless valid_header_value?(csrf) && valid_id?(conversation)

        new(parse_loopback(address), csrf, conversation, project_id: project.empty? ? nil : project)
      end

      def self.env_values(environment)
        raw = ENV_KEYS.map { |key| environment[key].to_s }
        raise Failure, 'invalid_env' unless raw.all? { |value| valid_utf8?(value) }

        [raw[0].strip, raw[1], raw[2].strip, raw[3].strip]
      end

      def self.valid_utf8?(value) = value.valid_encoding? && value.dup.force_encoding(Encoding::UTF_8).valid_encoding?
      def self.valid_header_value?(value) = value.valid_encoding? && !value.include?("\r") && !value.include?("\n")
      def self.valid_id?(value) = value.is_a?(String) && valid_utf8?(value) && value.match?(SAFE_ID)

      def self.parse_loopback(address)
        raise Failure, 'non_loopback_address' unless address.match?(EXPLICIT_PORT)

        uri = URI.parse("http://#{address}")
        raise Failure, 'non_loopback_address' unless valid_loopback_uri?(uri)

        uri
      rescue URI::InvalidURIError
        raise Failure, 'non_loopback_address'
      end

      def self.valid_loopback_uri?(uri)
        uri.scheme == 'http' && [uri.userinfo, uri.query, uri.fragment].all?(&:nil?) &&
          uri.path.empty? && LOOPBACK.include?(uri.hostname&.downcase) && (1..65_535).cover?(uri.port)
      end

      attr_reader :conversation_id, :project_id

      def initialize(uri, csrf, conversation_id, project_id: nil)
        @uri = uri
        @csrf = csrf
        @conversation_id = conversation_id
        @project_id = project_id
      end

      def get_conversation(id = @conversation_id)
        raise Failure, 'invalid_conversation_id' unless self.class.valid_id?(id)

        post('GetConversation', { 'conversationId' => id })
      end

      def list_conversations(page_size: 100, page_token: nil, project_id: nil)
        payload = { 'pageSize' => page_size }
        payload['pageToken'] = page_token unless page_token.to_s.empty?
        payload['projectId'] = project_id unless project_id.to_s.empty?
        post('ListConversations', payload)
      end

      # Self-only mutation: towers never rename, pin, tag, or archive another conversation.
      def update_self_annotations(annotations)
        post('UpdateConversation', { 'conversationId' => @conversation_id, 'annotations' => annotations },
             parse_body: false)
      end

      def create_conversation(payload) = post('CreateConversation', payload)

      def build_http(ip_address)
        require 'net/http'
        Net::HTTP.new(ip_address, @uri.port, nil).tap do |http|
          http.open_timeout = TIMEOUT_SECONDS
          http.read_timeout = TIMEOUT_SECONDS
        end
      end

      private

      def post(method_name, payload, parse_body: true)
        response = transmit(build_request(method_name, payload))
        raise Failure, "http_#{response.code}" unless response.is_a?(Net::HTTPSuccess)
        return {} unless parse_body

        parse_json(response.body)
      rescue Timeout::Error, SocketError, SystemCallError, IOError, Net::ProtocolError,
             Net::HTTPExceptions, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, JSON::GeneratorError
        raise Failure, 'request_failed'
      end

      # Loads net/http before anything here or in post's rescue list can need it; most commands never do.
      def build_request(method_name, payload)
        require 'net/http'
        request = Net::HTTP::Post.new("#{SERVICE}/#{method_name}")
        request['Content-Type'] = 'application/json'
        request['x-codeium-csrf-token'] = @csrf
        request.body = JSON.generate(payload)
        request
      end

      def transmit(request)
        targets = @uri.hostname.downcase == 'localhost' ? %w[127.0.0.1 ::1] : [@uri.hostname.downcase]
        targets.each_with_index do |ip_address, index|
          return build_http(ip_address).request(request)
        rescue Errno::ECONNREFUSED
          raise if index == targets.length - 1
        end
      end

      def parse_json(body)
        parsed = JSON.parse(body.to_s)
        raise Failure, 'invalid_response' unless parsed.is_a?(Hash)

        parsed
      rescue JSON::ParserError
        raise Failure, 'invalid_response'
      end
    end
  end
end
