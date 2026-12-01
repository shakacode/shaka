# frozen_string_literal: true

require 'json'
require 'shaka/branch_head/handover_command'

# A PR's comments held in memory, answering the gh calls `shaka handover` makes, so release and pickup run without
# the network. `login` names the account the next comment comes from; `before_post` runs once before one is stored.
module BranchHeadOwnershipFixture
  REQUEST = { repository: 'base/repo', number: '7' }.freeze
  IDENTITY = { 'agent' => 'Claude', 'provider' => 'Anthropic', 'model' => 'test-model', 'effort' => 'low' }.freeze
  HEAD = 'a' * 40

  # Fake GitHub: marked comments, account roles, and a hook that runs once before the next comment is stored.
  class FakeGitHub
    attr_accessor :login, :before_post, :checks
    attr_reader :comments, :role_lookups

    def initialize(roles)
      @roles = roles
      @comments = []
      @checks = []
      @role_lookups = []
    end

    def revoke_write(login) = @roles[login] = 'read'

    # GraphQL is refused, as in sessions that allow only REST.
    def call(argv, _chdir = nil)
      return ['', 'HTTP 403 GraphQL refused', false] if argv.intersect?(%w[graphql pr])
      return ["#{login}\n", '', true] if argv.include?('user')

      route(argv, argv.find { |part| part.start_with?('repos/') })
    end

    private

    def route(argv, path)
      return read(path) if path.match?(%r{/(pulls|commits)/})
      return role(path.split('/')[-2]) if path.end_with?('/permission')
      return write(argv, path) if argv.include?('-X')

      [listing, '', true]
    end

    # The PR over REST, and its checks as check runs; the commit status listing is empty.
    def read(path)
      return [JSON.generate('state' => 'open', 'head' => HEAD), '', true] if path.include?('/pulls/')

      [path.end_with?('check-runs') ? checks.map { JSON.generate(it) }.join("\n") : '', '', true]
    end

    def role(login)
      @role_lookups << login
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
        association = @roles.key?(comment['login']) ? 'COLLABORATOR' : 'NONE'
        JSON.generate(comment.merge('url' => rest(comment)['html_url'], 'type' => 'User', 'standing' => association))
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
    Shaka::BranchHead::HandoverCommand.define_singleton_method(:gh_runtime) { [['gh']] }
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

  # A checkout and a directory outside it, each holding an executable gh.
  def fake_gh_directories(dir)
    checkout, outside = %w[checkout outside].map { |name| File.join(dir, name) }
    FileUtils.mkdir_p([File.join(checkout, '.git'), File.join(checkout, 'bin'), outside])
    [File.join(checkout, 'bin'), outside].each { |bin| File.write(File.join(bin, 'gh'), '', perm: 0o755) }
    [checkout, outside]
  end

  def with_path(path)
    original = ENV.fetch('PATH')
    ENV['PATH'] = path
    yield
  ensure
    ENV['PATH'] = original
  end

  def command(operation, tag, **extra)
    content = { 'identity' => IDENTITY, 'owner_tag' => tag, 'remaining' => 'Write the docs' }
    Tempfile.create(%w[content .json]) do |file|
      file.write(JSON.generate(content.merge(extra.transform_keys(&:to_s))))
      file.close
      capture_io { @exit = Shaka::BranchHead::HandoverCommand.run([operation, '--pr', 'base/repo#7', '--content-file', file.path]) }
    end
    @exit
  end
end
