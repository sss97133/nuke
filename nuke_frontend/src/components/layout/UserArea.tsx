import React from 'react';

const loadDropdown = () => import('./UserDropdown');
const Dropdown = React.lazy(() => loadDropdown().then(({ UserDropdown }) => ({ default: UserDropdown })));

// Both headers mount this only for an existing session. Warm on mount so the
// first click can use the menu without sending its code to every visitor.
export function UserMenu(props: React.ComponentProps<typeof Dropdown>) {
  React.useEffect(() => {
    void loadDropdown().catch(() => { /* Leave import errors to the normal open path. */ });
  }, []);
  if (!props.isOpen) return null;
  const pending = (
    <>
      <div className="user-dropdown-backdrop" onClick={props.onClose} />
      <div className="user-dropdown">
        <button type="button" onClick={props.onClose}>Opening menu… Cancel</button>
      </div>
    </>
  );
  return (
    <React.Suspense fallback={pending}>
      <Dropdown {...props} />
    </React.Suspense>
  );
}

interface UserAreaProps {
  session: { user: { email?: string } };
  userProfile: { avatar_url?: string | null } | null;
  unreadCount: number;
  onClick: () => void;
}

export const UserArea: React.FC<UserAreaProps> = ({
  session,
  userProfile,
  unreadCount,
  onClick,
}) => {
  return (
    <button
      className="user-area"
      onClick={onClick}
      type="button"
      aria-label="User menu"
      aria-haspopup="true"
    >
      <div className="user-area-avatar">
        {userProfile?.avatar_url ? (
          <img
            src={userProfile.avatar_url}
            alt=""
            className="user-area-avatar-img"
          />
        ) : (
          <span className="user-area-avatar-fallback">
            {session?.user?.email?.[0]?.toUpperCase() || 'U'}
          </span>
        )}
        {unreadCount > 0 && (
          <span className="user-area-badge" aria-label={`${unreadCount} notifications`} />
        )}
      </div>
    </button>
  );
};
