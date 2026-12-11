defprotocol Eventful.Transit do
  @spec perform(struct, struct, binary, Keyword.t()) ::
          {:ok, Eventful.Transition.t()} | {:error, Eventful.Error.t()}
  def perform(resource, actor, event_name, options \\ [])
end
