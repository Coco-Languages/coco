# POST /login: params user[email], user[password]. El JWT va en el header `Authorization`,
# no en el cuerpo (contrato de devise-jwt que usa la extensión).
class Api::SessionsController < Api::BaseController
  def create
    creds = params.require(:user)
    user = User.find_by(email: creds[:email].to_s.strip.downcase)

    if user&.authenticate(creds[:password].to_s)
      response.headers["Authorization"] = "Bearer #{ApiToken.issue(user)}"
      render json: user.slice(:id, :email, :name)
    else
      render json: { error: "Invalid Email or password." }, status: :unauthorized
    end
  end

  # DELETE /users/logout
  def destroy
    ApiToken.revoke(request.headers["Authorization"])
    head :no_content
  end
end
