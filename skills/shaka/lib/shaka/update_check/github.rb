# frozen_string_literal: true

require 'rubygems/version'
require 'tmpdir'

module Shaka
  class UpdateCheck
    # A branch tracks commits. A release stays pinned and checks its own repository for a newer stable tag.
    module GitHub
      private

      def ask(repository, head)
        @compared = @target
        if @release
          request("repos/#{repository}/releases/latest") { |response| latest_release(repository, response) }
        else
          filter = '{status: .status, ahead_by: .ahead_by, oldest: .commits[0].commit.committer.date}'
          request("repos/#{repository}/compare/#{head}...#{@branch}", '--jq', filter) { |data| comparison(data, head) }
        end
      end

      def request(endpoint, *)
        output, error, ok = @runner.call(['gh', 'api', '--hostname', 'github.com', endpoint, *], Dir.tmpdir)
        return request_failed(error) unless ok

        response = JSON.parse(output)
        raise TypeError unless response.is_a?(Hash)

        yield response
      end

      def latest_release(repository, response)
        version = response['tag_name'].to_s[/\Av(\d+\.\d+\.\d+)\z/, 1]
        raise TypeError unless version && response.values_at('draft', 'prerelease') == [false, false]

        release_result(repository, version)
      end

      def release_result(repository, version)
        pin = "Pinned release #{@release}"
        return answer('current', "#{pin}. No newer stable release on #{repository}.") unless
          Gem::Version.new(version) > Gem::Version.new(@release)

        answer('available', "#{pin}. Shaka #{version} is available from #{repository}. " \
                            "To switch, install --release #{version} in a new directory with --take-over. " \
                            'Keep this checkout for active chats and rollback.')
      end
    end
  end
end
