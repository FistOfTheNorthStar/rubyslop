# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Ruby/ImpossibleGuard" do
  it "flags nil checks on a record that `find` or `create!` just returned" do
    found = offenses("Ruby/ImpossibleGuard", <<~RUBY)
      def show
        user = User.find(params[:id])
        return head :not_found unless user
        post = user.posts.create!(title:)
        raise "no post" if post.nil?
        render json: post&.title
      end
    RUBY
    expect(lines_of(found)).to eq [3, 5, 6]
    expect(found.first.message).to include("`find`, which raises")
  end

  it "flags `if x`, `x || fallback` and `x.present? &&` on a fresh object or collection" do
    found = offenses("Ruby/ImpossibleGuard", <<~RUBY)
      client = Client.new(token)
      if client
        client.ping
      end
      rows = Row.where(active: true)
      total = rows.present? && rows.sum(:cents)
      names = list.map(&:name)
      names || []
    RUBY
    expect(lines_of(found)).to eq [2, 6, 8]
  end

  it "leaves values that can be nil alone" do
    found = offenses("Ruby/ImpossibleGuard", <<~RUBY)
      def show
        user = User.find_by(id: params[:id])
        return head :not_found unless user
        match = users.find { |u| u.admin? }
        return if match.nil?
        first = users.find(&:admin?)
        return unless first
        body = JSON.parse(raw) rescue nil
        return unless body
      end
    RUBY
    expect(found).to eq []
  end

  it "stops trusting a variable once anything reassigns it" do
    found = offenses("Ruby/ImpossibleGuard", <<~RUBY)
      def run
        client = Client.new
        client = nil if offline?
        return unless client
        job = Job.new
        steps.each { |step| job = step.next_job }
        return unless job
      end
    RUBY
    expect(found).to eq []
  end

  it "leaves an `ensure` that may run before the assignment alone" do
    found = offenses("Ruby/ImpossibleGuard", <<~RUBY)
      def run
        connect
        file = File.new(path)
        file.read
      ensure
        file&.close
      end
    RUBY
    expect(found).to eq []
  end

  it "leaves module functions that share a name with a collection method alone" do
    found = offenses("Ruby/ImpossibleGuard", <<~RUBY)
      ready = IO.select([socket], nil, nil, 5)
      return :timeout unless ready
      moved = GC.compact
      log(moved) if moved
    RUBY
    expect(found).to eq []
  end

  it "leaves a value used as a value, not a condition, alone" do
    found = offenses("Ruby/ImpossibleGuard", <<~RUBY)
      user = User.new
      owner = other || user
      admin = user.admin? && user
      p user.nil?
    RUBY
    expect(found).to eq []
  end
end
