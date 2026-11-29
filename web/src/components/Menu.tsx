import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react';
import { createPortal } from 'react-dom';
import { Icon, type IconName } from './Icon';

export interface MenuItem {
  label: string;
  icon?: IconName;
  onSelect: () => void;
  danger?: boolean;
  checked?: boolean;
  hidden?: boolean;
}

interface Props {
  label: string;
  /** Button content; defaults to "…" icon. */
  trigger?: ReactNode;
  items: (MenuItem | 'separator')[];
  align?: 'left' | 'right';
  buttonClassName?: string;
  /**
   * Render the popover in a fixed-position portal (for triggers inside scrolling / clipped containers
   * such as shelves and cards). Closes on scroll and resize.
   */
  portal?: boolean;
  /** Optional heading shown at the top of the popover. */
  heading?: string;
  /** Show the label as a native tooltip on the trigger (default true). */
  tooltip?: boolean;
  dataNav?: boolean;
  tabIndex?: number;
}

/** Popover menu button. Arrow keys move between items (spatial nav scope), Escape closes. */
export function Menu({
  label,
  trigger,
  items,
  align = 'right',
  buttonClassName = 'icon-btn icon-btn--glass',
  portal,
  heading,
  tooltip = true,
  dataNav = true,
  tabIndex,
}: Props) {
  const [open, setOpen] = useState(false);
  const [pos, setPos] = useState<CSSProperties | null>(null);
  const wrap = useRef<HTMLDivElement>(null);
  const btn = useRef<HTMLButtonElement>(null);
  const pop = useRef<HTMLDivElement>(null);

  useLayoutEffect(() => {
    if (!open || !portal || !btn.current) return;
    const r = btn.current.getBoundingClientRect();
    const vh = window.innerHeight;
    const style: CSSProperties = { position: 'fixed', top: 'auto', bottom: 'auto', left: 'auto', right: 'auto' };
    if (align === 'right') style.right = Math.max(8, window.innerWidth - r.right);
    else style.left = Math.max(8, r.left);
    // Open upwards when there's not enough space below.
    if (vh - r.bottom < 260 && r.top > vh - r.bottom) style.bottom = vh - r.top + 6;
    else style.top = r.bottom + 6;
    setPos(style);
  }, [open, portal, align]);

  useEffect(() => {
    if (!open) return;
    const inside = (n: Node) => !!(wrap.current?.contains(n) || pop.current?.contains(n));
    const onDown = (e: MouseEvent) => {
      if (!inside(e.target as Node)) setOpen(false);
    };
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        setOpen(false);
        btn.current?.focus();
      }
    };
    const onScroll = (e: Event) => {
      if (pop.current && e.target instanceof Node && pop.current.contains(e.target)) return;
      setOpen(false);
    };
    document.addEventListener('mousedown', onDown);
    window.addEventListener('keydown', onKey, true);
    if (portal) {
      window.addEventListener('scroll', onScroll, true);
      window.addEventListener('resize', onScroll);
    }
    requestAnimationFrame(() => pop.current?.querySelector<HTMLElement>('.menu__item')?.focus());
    return () => {
      document.removeEventListener('mousedown', onDown);
      window.removeEventListener('keydown', onKey, true);
      window.removeEventListener('scroll', onScroll, true);
      window.removeEventListener('resize', onScroll);
    };
  }, [open, portal]);

  const visible = items.filter((i) => i === 'separator' || !i.hidden);

  const popover = open && (!portal || pos) && (
    <div
      ref={pop}
      className={`menu__popover glass menu__popover--${align} ${portal ? 'menu__popover--portal' : ''}`}
      style={portal ? pos ?? undefined : undefined}
      role="menu"
      aria-label={label}
      data-nav-scope
    >
      {heading && <div className="menu__heading">{heading}</div>}
      {visible.map((item, i) =>
        item === 'separator' ? (
          <div key={`sep-${i}`} className="menu__sep" role="separator" />
        ) : (
          <button
            key={item.label}
            role="menuitem"
            className={`menu__item ${item.danger ? 'menu__item--danger' : ''} ${item.checked ? 'is-checked' : ''}`}
            onClick={(e) => {
              e.preventDefault();
              e.stopPropagation();
              setOpen(false);
              item.onSelect();
            }}
            data-nav
          >
            {item.icon && <Icon name={item.icon} size={18} />}
            <span>{item.label}</span>
            {item.checked && <Icon name="check" size={16} className="menu__check" />}
          </button>
        ),
      )}
    </div>
  );

  return (
    <div className="menu" ref={wrap}>
      <button
        ref={btn}
        type="button"
        className={buttonClassName}
        aria-haspopup="menu"
        aria-expanded={open}
        aria-label={label}
        title={tooltip ? label : undefined}
        tabIndex={tabIndex}
        onClick={(e) => {
          e.preventDefault();
          e.stopPropagation();
          setOpen((o) => !o);
        }}
        data-nav={dataNav ? '' : undefined}
      >
        {trigger ?? <Icon name="more" size={22} strokeWidth={3} />}
      </button>
      {portal ? popover && createPortal(popover, document.body) : popover}
    </div>
  );
}
