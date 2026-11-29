// Round avatar: the user's profile picture (from Skjold Cloud / login, or uploaded) or the first letter.
import { useState } from 'react';
import { mediaUrl } from '../api/client';
import type { User } from '../api/types';

export function UserAvatar({ user, small }: { user: Pick<User, 'username' | 'displayName' | 'avatarUrl' | 'avatar'> | null | undefined; small?: boolean }) {
  const [broken, setBroken] = useState<string | null>(null);
  const src = mediaUrl(user?.avatarUrl);
  const cls = `avatar-circle ${small ? 'avatar-circle--sm' : ''}`;
  if (src && broken !== src) return <img className={`${cls} avatar-circle--img`} src={src} alt="" onError={() => setBroken(src)} />;
  // household profile emoji avatar (docs/PROFILES.md)
  if (user?.avatar?.kind === 'emoji')
    return (
      <span className={`${cls} avatar-circle--emoji`} style={{ background: user.avatar.bg }} aria-hidden>
        {user.avatar.value}
      </span>
    );
  return <span className={cls}>{(user?.displayName || user?.username || '?').slice(0, 1).toUpperCase()}</span>;
}
