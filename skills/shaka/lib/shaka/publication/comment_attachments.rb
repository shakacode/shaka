# frozen_string_literal: true

module Shaka
  # Posts a comment with files attached, such as a UI check's captures.
  #
  # Workaround: GitHub's attachment upload endpoint refuses GitHub App installation tokens
  # (cli/cli#14309), so `gh --attach` cannot work for an agent acting as an App bot. Until GitHub
  # accepts those tokens, the files for one are committed to the repository under a ref outside
  # refs/heads, so no branch or pull request changes, and the body links each file at that commit.
  # GitHub renders those links for anyone who can read the repository. Once uploads accept
  # installation tokens, delete this path and let every token use `--attach`.
  module CommentAttachments
    REF = 'refs/shaka/ui-checks'

    # gh uploads each "PATH#ALT TEXT" attachment, rewriting a body reference to the file;
    # the REST API alone cannot upload images.
    def post_comment(body, attachments: [])
      argv = %W[gh pr comment #{@number} --repo #{@repository} --body-file -]
      return capture(argv, input: publishable(link_captures(body, attachments))) if
        attachments.any? && installation_token?

      capture(argv + attachments.flat_map { |attachment| ['--attach', attachment] }, input: publishable(body))
    end

    private

    # GitHub answers this listing only for an installation token, so the token itself is never read.
    def installation_token?
      api('installation/repositories')
      true
    rescue Error
      false
    end

    # Mirrors gh's --attach: a body reference to a capture's path becomes its link, and a capture
    # the body does not reference is appended with its alt text.
    def link_captures(body, attachments)
      captures = attachments.each_with_index.map { |attachment, index| capture_file(attachment, index) }
      commit = capture_commit(captures)
      captures.reduce(body) do |text, capture|
        url = "https://github.com/#{@repository}/blob/#{commit}/#{capture[:name]}?raw=true"
        reference = "](#{capture[:path]})"
        text.include?(reference) ? text.gsub(reference, "](#{url})") : "#{text}\n![#{capture[:alt]}](#{url})\n"
      end
    end

    def capture_file(attachment, index)
      path, alt = attachment.split('#', 2)
      { path:, alt: alt || File.basename(path), name: "#{index}-#{File.basename(path).gsub(/[^\w.-]/, '-')}" }
    end

    def capture_commit(captures)
      tree = captures.map do |capture|
        content = [File.binread(capture[:path])].pack('m0')
        { path: capture[:name], mode: '100644', type: 'blob', sha: git_data('blobs', content:, encoding: 'base64') }
      end
      commit = git_data('commits', message: "UI captures for pull request ##{@number}",
                                   tree: git_data('trees', tree:), parents: [])
      api("repos/#{@repository}/git/refs", method: 'POST', fields: { ref: "#{REF}/#{@number}/#{commit}", sha: commit })
      commit
    end

    def git_data(kind, **fields) = api("repos/#{@repository}/git/#{kind}", method: 'POST', fields:).fetch('sha')
  end
end
