# frozen_string_literal: true

require 'json'

module Shaka
  module Install
    # The maintainer-approved checkout and link inventory for an inspected take-over.
    class TakeOverApproval
      COMMIT_ID = /\A(?:[0-9a-f]{40}|[0-9a-f]{64})\z/

      attr_reader :source, :destination, :revision

      def initialize(path)
        data = JSON.parse(File.read(path))
        raise ArgumentError, 'Take-over approval must be a JSON object' unless data.is_a?(Hash)

        @source, @source_revision, @destination, @revision, @links =
          data.values_at('source', 'source_revision', 'destination', 'revision', 'links')
        raise ArgumentError, 'Take-over approval needs canonical paths and full commit SHAs' unless valid_checkouts?
        raise ArgumentError, 'Take-over approval needs an inventory of host skill links' unless valid_links?
      rescue JSON::ParserError
        raise ArgumentError, 'Take-over approval is invalid JSON'
      end

      def verify_source(checkout) = verify_checkout('Source', checkout, source, @source_revision)
      def verify_destination(checkout) = verify_checkout('Destination', checkout, destination, revision)

      def verify_links(links)
        actual = links.reduce({}) { |inventory, entry| inventory.merge(entry.approval_links) }
        return if actual == @links

        raise ArgumentError, 'Take-over host links differ from the approved inventory'
      end

      private

      def valid_checkouts?
        absolute_path?(@source) && absolute_path?(@destination) && @source != @destination &&
          [@source_revision, @revision].all? { |sha| sha.is_a?(String) && COMMIT_ID.match?(sha) }
      end

      def valid_links?
        @links.is_a?(Hash) && !@links.empty? && @links.all? do |path, target|
          absolute_path?(path) && (target.nil? || (target.is_a?(String) && !target.empty?))
        end
      end

      def absolute_path?(path) = path.is_a?(String) && File.absolute_path?(path)

      def verify_checkout(label, checkout, path, expected)
        unless checkout.root == path && File.realpath(path) == path
          raise ArgumentError, "#{label} checkout does not match the approved path"
        end

        head = checkout.revision
        return if head == expected

        raise ArgumentError, "#{label} checkout is at #{head}; approved revision is #{expected}"
      end
    end
  end
end
