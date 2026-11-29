# frozen_string_literal: true

require 'rbconfig'
require 'json'
require 'net/http'
require 'optparse'
require 'uri'

module Shaka
  # Reads and renames the current Antigravity 2.0 conversation via local ConversationService.
  module AntigravityChatName
    SERVICE = '/product.v1.ConversationService'
    LOOPBACK = %w[localhost 127.0.0.1 ::1].freeze
    EXPLICIT_PORT = %r{\A(?:\[::1\]|[^:\s/]+):\d+\z}
    TIMEOUT_SECONDS = 5

    # Localhost-only HTTP client that bypasses proxies and keeps CSRF credentials out of diagnostics.
    class Client
      class Failure < StandardError; end

      def self.from_env(environment)
        address, csrf, conversation = env_values(environment)
        raise Failure, 'missing_env' if [address, csrf, conversation].any?(&:empty?)
        raise Failure, 'invalid_env' unless valid_header_value?(csrf)

        new(parse_loopback(address), csrf, conversation)
      end

      def self.env_values(environment)
        raw = %w[ANTIGRAVITY_LS_ADDRESS ANTIGRAVITY_CSRF_TOKEN ANTIGRAVITY_CONVERSATION_ID].map { environment[it].to_s }
        raise Failure, 'invalid_env' unless raw.all? { valid_utf8?(it) }

        [raw[0].strip, raw[1], raw[2].strip]
      end

      def self.valid_utf8?(value)
        value.valid_encoding? && value.dup.force_encoding(Encoding::UTF_8).valid_encoding?
      end

      def self.valid_header_value?(value)
        value.valid_encoding? && !value.include?("\r") && !value.include?("\n")
      end

      def self.parse_loopback(address)
        raise Failure, 'non_loopback_address' unless address.match?(EXPLICIT_PORT)

        uri = URI.parse("http://#{address}")
        raise Failure, 'non_loopback_address' unless valid_loopback_uri?(uri)

        uri
      rescue URI::InvalidURIError
        raise Failure, 'non_loopback_address'
      end

      def self.valid_loopback_uri?(uri)
        return false unless uri.scheme == 'http' && [uri.userinfo, uri.query, uri.fragment].all?(&:nil?)

        uri.path.empty? && LOOPBACK.include?(uri.hostname&.downcase) && (1..65_535).cover?(uri.port)
      end

      attr_reader :conversation_id

      def initialize(uri, csrf, conversation_id)
        @uri = uri
        @csrf = csrf
        @conversation_id = conversation_id
      end

      def fetch_conversation
        post('GetConversation', 'conversationId' => @conversation_id)
      end

      def update_annotations(annotations)
        post('UpdateConversation', 'conversationId' => @conversation_id, 'annotations' => annotations)
      end

      def build_http(ip_address)
        http = Net::HTTP.new(ip_address, @uri.port, nil)
        http.open_timeout = TIMEOUT_SECONDS
        http.read_timeout = TIMEOUT_SECONDS
        http
      end

      private

      def post(method_name, payload)
        response = transmit(build_request(method_name, payload))
        raise Failure, "http_#{response.code}" unless response.is_a?(Net::HTTPSuccess)

        parse_json(response.body)
      rescue Timeout::Error, SocketError, SystemCallError, IOError, Net::ProtocolError,
             Net::HTTPExceptions, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, JSON::GeneratorError
        raise Failure, 'request_failed'
      end

      def build_request(method_name, payload)
        request = Net::HTTP::Post.new("#{SERVICE}/#{method_name}")
        request['Content-Type'] = 'application/json'
        request['x-codeium-csrf-token'] = @csrf
        request.body = JSON.generate(payload)
        request
      end

      def transmit(request)
        targets = numeric_loopback_targets
        targets.each_with_index do |ip_address, index|
          return build_http(ip_address).request(request)
        rescue Errno::ECONNREFUSED
          raise if index == targets.length - 1
        end
      end

      def numeric_loopback_targets
        host = @uri.hostname.downcase
        host == 'localhost' ? %w[127.0.0.1 ::1] : [host]
      end

      def parse_json(body)
        parsed = JSON.parse(body.to_s)
        raise Failure, 'invalid_response' unless parsed.is_a?(Hash)

        parsed
      rescue JSON::ParserError
        raise Failure, 'invalid_response'
      end
    end

    # Coordinates title preservation, annotation merging, and read-back verification.
    class Session
      def initialize(client)
        @client = client
      end

      def read
        current = validated_conversation(@client.fetch_conversation)
        return { 'status' => 'fallback', 'reason' => 'invalid_response' } unless current

        { 'status' => 'ok', 'title' => extract_title(current) }
      end

      def rename(new_title, previous: nil)
        return { 'status' => 'fallback', 'reason' => 'invalid_title' } unless valid_title?(new_title)

        current = validated_conversation(@client.fetch_conversation)
        return { 'status' => 'fallback', 'reason' => 'invalid_response' } unless current

        existing = extract_title(current)
        return { 'status' => 'preserved', 'title' => existing } if preserve?(existing, previous)

        apply_rename(current, new_title)
      end

      private

      def validated_conversation(conversation)
        return nil unless conversation.is_a?(Hash) && conversation['id'] == @client.conversation_id

        annotations = conversation['annotations']
        return nil unless annotations.nil? || annotations.is_a?(Hash)

        conversation
      end

      def valid_title?(title)
        title.is_a?(String) && title.valid_encoding? && !title.strip.empty? &&
          !title.include?("\n") && !title.include?("\r")
      end

      def preserve?(existing, previous)
        !existing.nil? && !existing.empty? && existing != previous
      end

      def apply_rename(current, new_title)
        @client.update_annotations(merged_annotations(current, new_title))
        readback = validated_conversation(@client.fetch_conversation)
        return { 'status' => 'fallback', 'reason' => 'invalid_response' } unless readback

        confirmed = extract_title(readback)
        return { 'status' => 'renamed', 'title' => confirmed } if confirmed == new_title

        { 'status' => 'fallback', 'reason' => 'readback_mismatch', 'title' => confirmed }
      end

      def merged_annotations(conversation, new_title)
        existing = conversation['annotations']
        (existing.is_a?(Hash) ? existing.dup : {}).merge('title' => new_title)
      end

      def extract_title(conversation)
        annotations = conversation['annotations']
        title = annotations.is_a?(Hash) ? annotations['title'] : nil
        title.is_a?(String) && !title.empty? ? title : nil
      end
    end

    def self.run(argv, env: ENV, stdout: $stdout)
      result = execute(parse_options(argv), env:)
      stdout.puts(JSON.generate(result))
      result['status'] == 'fallback' ? 1 : 0
    rescue OptionParser::ParseError, SystemCallError, IOError
      stdout.puts(JSON.generate('status' => 'fallback', 'reason' => 'invalid_arguments'))
      1
    end

    def self.parse_options(argv)
      options = { mode: :rename, title_file: nil, previous_file: nil }
      remaining = option_parser(options).parse(argv)
      validate_options(options, remaining)
      options
    end

    def self.validate_options(options, remaining)
      raise OptionParser::ParseError, 'unexpected arguments' unless remaining.empty?

      if options[:mode] == :get
        raise OptionParser::ParseError, 'unexpected file flag' if options[:title_file] || options[:previous_file]
      elsif options[:title_file].nil?
        raise OptionParser::ParseError, 'missing title file'
      end
    end

    def self.option_parser(options)
      OptionParser.new do |parser|
        parser.on('--get') { options[:mode] = :get }
        parser.on('--title-file PATH') { |path| options[:title_file] = path }
        parser.on('--previous-file PATH') { |path| options[:previous_file] = path }
      end
    end

    def self.execute(options, env:)
      session = Session.new(Client.from_env(env))
      return session.read if options[:mode] == :get

      title = read_file_text(options[:title_file])
      previous = options[:previous_file] ? read_file_text(options[:previous_file]) : nil
      session.rename(title, previous:)
    rescue Client::Failure => e
      { 'status' => 'fallback', 'reason' => e.message }
    end

    def self.read_file_text(path)
      raw = File.binread(path).force_encoding(Encoding::UTF_8)
      raw.valid_encoding? ? raw.sub(/\r?\n\z/, '') : raw
    end
  end
end
