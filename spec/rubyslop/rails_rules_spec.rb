# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Rails rules" do
  let(:controller) { "app/controllers/users_controller.rb" }

  describe "Rails/RenderWholeRecord" do
    it "flags records rendered straight to JSON" do
      found = offenses("Rails/RenderWholeRecord", <<~RUBY, path: controller)
        class UsersController < ApplicationController
          before_action { @user = User.find(params[:id]) }
          def show = render(json: @user)
          def index
            users = current_team.users.where(active: true)
            render json: users
          end
          def first = render(json: User.first)
        end
      RUBY
      expect(lines_of(found)).to eq [3, 6, 8]
    end

    it "flags a memoized record" do
      found = offenses("Rails/RenderWholeRecord", <<~RUBY, path: controller)
        class UsersController < ApplicationController
          def show
            @user ||= User.find(params[:id])
            render json: @user
          end
        end
      RUBY
      expect(lines_of(found)).to eq [4]
    end

    it "leaves instance variables alone when it cannot see a record being assigned" do
      found = offenses("Rails/RenderWholeRecord", <<~RUBY, path: controller)
        class UsersController < ApplicationController
          def stats
            @stats ||= compute
            render json: @stats
          end
          def index = render(json: @things)
        end
      RUBY
      expect(found).to eq []
    end

    it "accepts hashes and serialized output" do
      found = offenses("Rails/RenderWholeRecord", <<~RUBY, path: controller)
        class UsersController < ApplicationController
          def error
            body = { error: "nope" }
            render json: body, status: :bad_request
          end
          def show = render(json: serialize(User.find(params[:id])))
        end
      RUBY
      expect(found).to eq []
    end
  end

  describe "Rails/BroadAuthSkip" do
    it "flags an unexplained controller-wide skip of an auth callback" do
      found = offenses("Rails/BroadAuthSkip", <<~RUBY, path: controller)
        class UsersController < ApplicationController
          skip_before_action :authenticate_user!
          skip_before_action :verify_authenticity_token, only: :create
          # Only ever acts on current_user's own record.
          skip_after_action :verify_authorized
          skip_before_action :set_locale
        end
      RUBY
      expect(lines_of(found)).to eq [2]
    end
  end

  describe "Rails/OutdatedIdiom" do
    it "flags removed and superseded APIs" do
      found = offenses("Rails/OutdatedIdiom", <<~RUBY, path: controller)
        Rails.application.secrets.api_key
        user.update_attributes(name: "x")
        params.require(:user).permit(:name)
        Time.current.to_s(:db)
      RUBY
      expect(lines_of(found)).to eq [1, 2, 3, 4]
    end

    it "leaves to_s with a string or radix argument alone" do
      found = offenses("Rails/OutdatedIdiom", %(amount.to_s("F")\ncount.to_s(2)\n), path: controller)
      expect(found).to eq []
    end

    it "only suggests params.expect on Rails 8" do
      found = offenses("Rails/OutdatedIdiom", "params.require(:user).permit(:name)", path: controller, rails: "7.2.0")
      expect(found).to eq []
    end

    it "skips migrations" do
      found = offenses("Rails/OutdatedIdiom", "ActiveRecord::Base.connection.execute(sql)",
                       path: "db/migrate/20160418084906_convert.rb")
      expect(found).to eq []
    end
  end
end
