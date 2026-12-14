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

  context "when some routes can't be read statically" do
    let(:routes) { %(Rails.application.routes.draw do\n  ROUTES.each { |name| resources name }\n  get "legacy", to: "legacy#index"\nend\n) }

    it "stays quiet about unrouted actions" do
      expect(check("app/controllers/admin/users_controller.rb")).to be_empty
    end
  end
end
