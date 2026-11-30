// Round avatar: the user's profile picture (from Skjold Cloud / login, or uploaded) or the first letter.
// With the Skjold ring around it when the session is from «Logg inn med Skjold» (User.skjoldSession).
import { useState } from 'react';
import { mediaUrl } from '../api/client';
import type { User } from '../api/types';
import { SkjoldRing } from './SkjoldRing';

type AvatarUser = Pick<User, 'username' | 'displayName' | 'avatarUrl' | 'avatar' | 'skjoldSession'>;

export function UserAvatar({ user, small, bg }: { user: AvatarUser | null | undefined; small?: boolean; bg?: string }) {
  return (
    <SkjoldRing on={user?.skjoldSession} size={small ? 28 : 32} bg={bg} title="Logget inn med Skjold">
      <AvatarFace user={user} small={small} />
    </SkjoldRing>
  );
}

function AvatarFace({ user, small }: { user: AvatarUser | null | undefined; small?: boolean }) {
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
