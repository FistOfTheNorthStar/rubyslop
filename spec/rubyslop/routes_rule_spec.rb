# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Rails/RouteActionMismatch" do
  let(:controllers) do
    {
      "app/controllers/application_controller.rb" => "class ApplicationController < ActionController::Base\nend\n",
      "app/controllers/concerns/archivable.rb" => "module Archivable\n  def archived = head(:ok)\nend\n",
      "app/controllers/admin/base_controller.rb" =>
        "module Admin\n  class BaseController < ApplicationController\n    def index = head(:ok)\n  end\nend\n",
      "app/controllers/admin/users_controller.rb" => <<~RUBY,
        module Admin
          class UsersController < BaseController
            include Archivable
            def show = head(:ok)
            def stats = head(:ok)
            def helper_thing = 1
            private def secret = 2
          end
        end
      RUBY
      "app/controllers/photos_controller.rb" => <<~RUBY,
        class PhotosController < ApplicationController
          def index = head(:ok)
          def show = head(:ok)
          def preview = head(:ok)

          private

          def set_photo = 1
        end
      RUBY
      "app/controllers/legacy_controller.rb" => "class LegacyController < ApplicationController\n  def index = 1\nend\n",
      "app/controllers/users/sessions_controller.rb" =>
        "class Users::SessionsController < Devise::SessionsController\n  def create = super\nend\n"
    }
  end

  let(:routes) do
    <<~RUBY
      Rails.application.routes.draw do
        devise_for :users, controllers: { sessions: "users/sessions" }
        get "up" => "rails/health#show"
        concern :archivable do
          get :archived, on: :collection
        end
        resources :photos do
          get :preview, on: :member
        end
        namespace :admin do
          resources :users, only: %i[index show], concerns: :archivable do
            get :stats, on: :collection
            post :ban, on: :member
          end
          get :dashboard
        end
        get "reports", to: "reports#index"
      end
    RUBY
  end

  def check(path)
    files = controllers.merge("config/routes.rb" => routes)
    offenses("Rails/RouteActionMismatch", files.fetch(path), path:, others: files.except(path))
  end

  it "flags routes whose controller or action does not exist" do
    found = check("config/routes.rb")
    expect(found.map { |offense| [offense.line, offense.message[/\A`[^`]+`/]] })
      .to eq [[7, "`resources :photos`"], [13, "`post :ban`"], [15, "`get :dashboard`"], [17, "`get \"reports\"`"]]
    expect(found.first.message).to include("routes create, new, edit, update, destroy to PhotosController")
  end

  it "flags public controller methods that no route reaches, and controllers no route reaches" do
    expect(check("app/controllers/admin/users_controller.rb").map(&:message))
      .to eq ["`helper_thing` is public, so it is an action, but no route reaches it; make it private or route it"]
    expect(check("app/controllers/legacy_controller.rb").map(&:message))
      .to eq ["No route reaches LegacyController; delete it or route it"]
  end

  it "leaves base classes, devise controllers and fully routed controllers alone" do
    %w[app/controllers/admin/base_controller.rb app/controllers/users/sessions_controller.rb
       app/controllers/photos_controller.rb app/controllers/application_controller.rb].each do |path|
      expect(check(path)).to be_empty, path
    end
  end

  context "when config/application.rb adds route files that draw their own routes" do
    let(:split) do
      { "config/routes/v1/legacy.rb" => %(Rails.application.routes.draw do\n  get "legacy", to: "legacy#index"\n  get "old", to: "legacy#gone"\nend\n) }
    end

    def check(path)
      files = controllers.merge("config/routes.rb" => routes).merge(split)
      offenses("Rails/RouteActionMismatch", files.fetch(path), path:, others: files.except(path))
    end

    it "counts their routes and checks them" do
      expect(check("app/controllers/legacy_controller.rb")).to be_empty
      expect(check("config/routes/v1/legacy.rb").map(&:message))
        .to eq ["`get \"old\"` routes to `legacy#gone`, but LegacyController has no public `gone` action or template"]
    end
  end

  context "with singular resources" do
    let(:routes) do
      %(Rails.application.routes.draw do\n  resource :feedback, only: :show\n  resource :preferences, only: :show\n  resource :person, only: :show\n  resource :category, only: :show\nend\n)
    end

    it "names the controller the way Rails inflects it, including the app's own inflections" do
      files = %w[feedback preferences people categories].to_h do |name|
        class_name = "#{name.capitalize}Controller"
        ["app/controllers/#{name}_controller.rb", "class #{class_name} < ApplicationController\n  def show = head(:ok)\nend\n"]
      end
      files["config/initializers/inflections.rb"] =
        %(ActiveSupport::Inflector.inflections do |inflect|\n  inflect.uncountable %w[feedback]\n  inflect.irregular "person", "people"\nend\n)
      files = controllers.merge(files).merge("config/routes.rb" => routes)

      expect(offenses("Rails/RouteActionMismatch", routes, path: "config/routes.rb", others: files.except("config/routes.rb")))
        .to be_empty
    end
  end

  context "with Rails' default irregular plurals and acronyms" do
    let(:routes) do
      %(Rails.application.routes.draw do\n  resource :person, only: :show\n  resources :oauth_tokens, only: :index\nend\n)
    end
    let(:files) do
      {
        "app/controllers/people_controller.rb" => "class PeopleController < ApplicationController\n  def show = head(:ok)\nend\n",
        "app/controllers/oauth_tokens_controller.rb" =>
          "class OAuthTokensController < ApplicationController\n  def index = head(:ok)\nend\n",
        "config/initializers/inflections.rb" =>
          %(ActiveSupport::Inflector.inflections(:en) do |inflect|\n  inflect.acronym "OAuth"\nend\n),
        "config/routes.rb" => routes
      }
    end

    def check(path) = offenses("Rails/RouteActionMismatch", files.fetch(path), path:, others: controllers.merge(files).except(path))

    it "finds the controllers the routes name" do
      expect(check("config/routes.rb")).to be_empty
    end

    it "sees that the acronym controller is routed" do
      expect(check("app/controllers/oauth_tokens_controller.rb")).to be_empty
    end
  end

  context "with resource options" do
    def check_routes(routes, extra = {})
      files = controllers.merge(extra)
      offenses("Rails/RouteActionMismatch", routes, path: "config/routes.rb", others: files)
    end

    it "does not guess the actions when only: is not a literal" do
      routes = %(Rails.application.routes.draw do\n  resources :photos, only: ACTIONS\n  resources :legacy, except: SKIPPED\nend\n)
      expect(check_routes(routes)).to be_empty
    end

    it "still checks the actions a literal only: lists" do
      routes = %(Rails.application.routes.draw do\n  resources :photos, only: %i[index create]\nend\n)
      expect(check_routes(routes).map(&:message))
        .to eq ["`resources :photos` routes create to PhotosController, which doesn't define it; list the real actions with `only:`"]
    end

    it "applies module: to the resources nested inside" do
      parts = { "app/controllers/admin/parts_controller.rb" =>
                  "module Admin\n  class PartsController < ApplicationController\n    def index = head(:ok)\n  end\nend\n" }
      routes = <<~ROUTES
        Rails.application.routes.draw do
          resources :users, only: :show, module: :admin do
            resources :parts, only: :index
            get :stats, on: :collection
          end
          resources :photos, only: :index do
            resources :parts, only: :index
          end
        end
      ROUTES
      expect(check_routes(routes, parts).map { |offense| [offense.line, offense.message] })
        .to eq [[7, "`resources :parts` routes to PartsController, which doesn't exist"]]
    end
  end

  context "when some routes can't be read statically" do
    let(:routes) { %(Rails.application.routes.draw do\n  ROUTES.each { |name| resources name }\n  get "legacy", to: "legacy#index"\nend\n) }

    it "stays quiet about unrouted actions" do
      expect(check("app/controllers/admin/users_controller.rb")).to be_empty
    end
  end
end
