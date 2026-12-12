# frozen_string_literal: true

require 'securerandom'

module Isureal
  class App
    CREATE_FRIEND_REQUEST_REQUEST = {
      recipient_id: { json: 'recipientId' },
    }.freeze

    TRANSITION_FRIEND_REQUEST_REQUEST = {
      request_id: { param: 'requestId' },
      action: { param: 'action' },
    }.freeze

    FRIEND_REQUEST_TRANSITIONS = {
      'accept' => 'accepted',
      'reject' => 'rejected',
      'cancel' => 'cancelled',
    }.freeze

    FRIEND_REQUEST_COLUMNS = 'id, requester_id, recipient_id, status, created_at, updated_at'

    # 申請を作るときの状態確認（$1=申請者, $2=相手, $3/$4=2人の id の小さい方/大きい方）
    FRIEND_REQUEST_STATE = <<~SQL
      SELECT EXISTS(SELECT 1 FROM block_relations
                    WHERE (blocker_id = $1 AND blocked_id = $2) OR (blocker_id = $2 AND blocked_id = $1)) AS blocked,
             EXISTS(SELECT 1 FROM friendships WHERE user_low_id = $3 AND user_high_id = $4) AS friends,
             pending.id AS pending_id, pending.requester_id AS pending_requester_id
      FROM (SELECT 1) one
      LEFT JOIN LATERAL (
        SELECT id, requester_id FROM friend_requests
        WHERE status = 'pending' AND ((requester_id = $1 AND recipient_id = $2) OR (requester_id = $2 AND recipient_id = $1))
        LIMIT 1
      ) pending ON true
    SQL

    def friend_request_response(request)
      { relationId: request.id, status: request.status, updatedAt: Response.format_time(request.updated_at) }
    end

    def create_friend_request_handler
      input = bind(CREATE_FRIEND_REQUEST_REQUEST)
      actor = current_session.user_id
      recipient_id = input[:recipient_id]
      request = relationship_transaction(actor, recipient_id) do |tx|
        low, high = [actor, recipient_id].minmax
        # ブロック・友達関係・保留中の申請を1回の往復でまとめて確かめる（以前は3往復）
        state = tx.get!(FRIEND_REQUEST_STATE, actor, recipient_id, low, high)
        raise APIError.new(409, 'relationship_conflict') if state[:blocked] || state[:friends]

        if state[:pending_id]
          raise APIError.new(409, 'relationship_conflict') if state[:pending_requester_id] == actor

          # 相手からの保留中の申請があれば承認して友達にする
          row = tx.get!("UPDATE friend_requests SET status='accepted', updated_at=clock_timestamp() WHERE id=$1 RETURNING #{FRIEND_REQUEST_COLUMNS}", state[:pending_id])
          request = FriendRequest.new(**row)
          insert_friendship(tx, request)
          request
        else
          row = tx.get!(<<~SQL, SecureRandom.uuid, actor, recipient_id)
            INSERT INTO friend_requests (id, requester_id, recipient_id, status, created_at, updated_at)
            VALUES ($1, $2, $3, 'pending', clock_timestamp(), clock_timestamp())
            RETURNING #{FRIEND_REQUEST_COLUMNS}
          SQL
          FriendRequest.new(**row)
        end
      end
      json_response(201, friend_request_response(request))
    end

    def transition_friend_request_handler
      input = bind(TRANSITION_FRIEND_REQUEST_REQUEST)
      status = FRIEND_REQUEST_TRANSITIONS[input[:action]]
      raise APIError.new(403, 'relationship_action_forbidden') if status.nil?

      actor = current_session.user_id
      request = get_friend_request(db, input[:request_id])
      raise APIError.new(404, 'relationship_not_found') if request.nil?
      if (status == 'cancelled' && actor != request.requester_id) || (status != 'cancelled' && actor != request.recipient_id)
        raise APIError.new(403, 'relationship_action_forbidden')
      end

      request = relationship_transaction(request.requester_id, request.recipient_id) do |tx|
        # 申請の再取得とブロックの確認を1回の往復にまとめる
        row = tx.get(<<~SQL, input[:request_id])
          SELECT #{FRIEND_REQUEST_COLUMNS},
                 EXISTS(SELECT 1 FROM block_relations b
                        WHERE (b.blocker_id = f.requester_id AND b.blocked_id = f.recipient_id)
                           OR (b.blocker_id = f.recipient_id AND b.blocked_id = f.requester_id)) AS blocked
          FROM friend_requests f WHERE f.id = $1
        SQL
        raise NoRowsError if row.nil?

        blocked = row.delete(:blocked)
        request = FriendRequest.new(**row)
        raise APIError.new(403, 'relationship_action_forbidden') if request.status != 'pending'

        if status == 'accepted'
          raise APIError.new(409, 'relationship_conflict') if blocked

          insert_friendship(tx, request)
        end
        FriendRequest.new(**tx.get!("UPDATE friend_requests SET status=$2, updated_at=clock_timestamp() WHERE id=$1 RETURNING #{FRIEND_REQUEST_COLUMNS}", request.id, status))
      end
      json_response(200, friend_request_response(request))
    end
  end
end
