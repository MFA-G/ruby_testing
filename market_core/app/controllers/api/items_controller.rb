module Api
  class ItemsController < BaseController
    # GET /api/items
    def index
      items = Item.order(:category, :name)

      render json: {
        categories: items.map(&:category).uniq,
        items: items.map { |item| serialize_item(item) }
      }
    end
  end
end
