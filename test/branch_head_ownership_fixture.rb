# frozen_string_literal: true

require 'json'
require 'shaka/branch_head/handover_command'

# A PR's comments held in memory, answering the gh calls `shaka handover` makes, so release and pickup run without
# the network. `login` names the account the next comment comes from; `before_post` runs once before one is stored.
module BranchHeadOwnershipFixture
  REQUEST = { repository: 'base/repo', number: '7' }.freeze
  IDENTITY = { 'agent' => 'Claude', 'provider' => 'Anthropic', 'model' => 'test-model', 'effort' => 'low' }.freeze
  HEAD = 'a' * 40
  PULL = { 'state' => 'OPEN', 'headRefOid' => HEAD, 'statusCheckRollup' => [] }.freeze

  # Fake GitHub: marked comments, account roles, and a hook that runs once before the next comment is stored.
  class FakeGitHub
    attr_accessor :login, :before_post
    attr_reader :comments

    def initialize(roles)
      @roles = roles
      @comments = []
    end

    def call(argv, _chdir = nil)
      return [JSON.generate(PULL), '', true] if argv.include?('pr')
      return ["#{login}\n", '', true] if argv.include?('user')

      path = argv.find { |part| part.start_with?('repos/') }
      return role(path.split('/')[-2]) if path.end_with?('/permission')
      return write(argv, path) if argv.include?('-X')

      [listing, '', true]
    end

    private

    def role(login)
      role = @roles[login]
      if role
        ["#{role == 'maintain' ? 'write' : role} #{role}\n", '', true]
      else
        ['', 'HTTP 404', false]
      end
    end

    def write(argv, path)
      body = argv[argv.index('-f') + 1].delete_prefix('body=')
      return edit(path.split('/').last.to_i, body) if argv.include?('PATCH')

      store(login, body)
    end

    def store(author, body)
      before_post.tap { self.before_post = nil }&.call
      @comments << (comment = { 'id' => @comments.size + 1, 'login' => author, 'body' => body })
      [JSON.generate(rest(comment)), '', true]
    end

    def edit(id, body)
      comment = @comments.find { |each| each['id'] == id }
      comment['body'] = body
      [JSON.generate(rest(comment)), '', true]
    end

    def rest(comment) = comment.merge('html_url' => "https://github.com/base/repo/pull/7#c#{comment['id']}")

    def listing
      @comments.map do |comment|
        JSON.generate(comment.merge('url' => rest(comment)['html_url'], 'type' => 'User'))
      end.join("\n")
    end
  end

  def setup
    @github = FakeGitHub.new('owner' => 'write', 'teammate' => 'write', 'other' => 'write', 'maint' => 'maintain',
                             'visitor' => 'read')
    @original_new = Shaka::Doctor::BoundedCommand.method(:new)
    github = @github
    Shaka::Doctor::BoundedCommand.define_singleton_method(:new) { |**| github }
    @original_cli = Shaka::BranchHead::HandoverCommand.method(:gh_runtime)
    Shaka::BranchHead::HandoverCommand.define_singleton_method(:gh_runtime) { |_root| ['gh'] }
  end

  def teardown
    Shaka::Doctor::BoundedCommand.define_singleton_method(:new, @original_new)
    Shaka::BranchHead::HandoverCommand.define_singleton_method(:gh_runtime, @original_cli)
  end

  private

  def ownership = Shaka::BranchHead::Ownership.new(REQUEST, ['gh'])

  def handover(tag, **extra)
    content = { 'identity' => IDENTITY, 'owner_tag' => tag,
                'remaining' => 'Write the docs' }.merge(extra.transform_keys(&:to_s))
    Shaka::BranchHead::Handover.new(ownership, content)
  end

  def release(tag, as: 'owner', maintainer: false, **extra)
    @github.login = as
    handover(tag, **extra).release({ 'head' => HEAD, 'checks' => [] }, maintainer:)
  end

  def pickup(tag, as: 'teammate', override: false)
    @github.login = as
    handover(tag).pickup(override:)
  end

  def status(tag) = Shaka::BranchHead::HandoverCommand.status(ownership, tag)['state']

  def last_comment = @github.comments.last['body']

  def assert_no_new_comment
    posted = @github.comments.size
    yield

    assert_equal posted, @github.comments.size
  end
end
